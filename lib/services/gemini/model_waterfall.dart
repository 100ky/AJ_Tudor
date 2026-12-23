import 'package:dio/dio.dart';

import '../../core/utils/logger.dart';
import 'gemini_rest_core.dart';

/// Výsledek [ModelWaterfall.run]: odpověď některého modelu, nebo důvod, proč žádná není.
sealed class WaterfallResult<T> {
  const WaterfallResult();
}

/// Model [model] vrátil použitelnou odpověď [value].
final class ModelAnswer<T> extends WaterfallResult<T> {
  final T value;
  final String model;

  const ModelAnswer(this.value, this.model);
}

/// Použitelnou odpověď nevrátil žádný model.
final class NoModelAnswer<T> extends WaterfallResult<T> {
  final NoAnswerReason reason;

  /// Poslední chyba; prázdná, když modely odpověděly, ale odpověď se nedala použít.
  final String lastError;

  const NoModelAnswer(this.reason, this.lastError);
}

/// Proč kaskáda skončila bez odpovědi.
enum NoAnswerReason {
  /// Server odmítl API klíč. Odmítly by ho všechny modely, další se nezkouší.
  rejectedKey,

  /// Telefon je bez sítě, další modely se nezkouší.
  offline,

  /// Vyzkoušely se všechny modely v řadě.
  exhausted,
}

/// Zkouší modely po řadě, dokud některý neodpoví.
///
/// Jediné místo s pravidly, co dělat po chybě modelu. Dřív měla každá služba (rozbor, překlad,
/// výslovnost, opravný přepis, syntéza řeči) vlastní kopii smyčky a kopie se lišily: jen
/// některé uměly vynechat neexistující model nebo poznat výpadek sítě.
class ModelWaterfall {
  /// Název úlohy do logu, např. „Překlad“.
  final String task;

  /// Na jak dlouho vynechat model po přetížení nebo timeoutu (opakované selhání čekání prodlužuje).
  final Duration overloadCooldown;

  final ModelCooldownTracker _cooldowns = ModelCooldownTracker();

  /// Model, který naposledy odpověděl, pro každou řadu zvlášť. Řada začíná modelem z nastavení
  /// a úspěch jiné úlohy ho nesmí nahradit: dřív stačila rada režiséra z flash-lite a chat
  /// i dril na něm zůstaly až do restartu aplikace.
  final Map<String, String> _lastWorking = {};

  ModelWaterfall(this.task, {required this.overloadCooldown});

  /// Na jak dlouho vynechat model, který neexistuje (404). Bez cooldownu by zůstal jediný
  /// „dostupný“, když jsou ostatní přetížené, a další pokus by na jeho 404 hned skončil.
  static const Duration missingModelCooldown = Duration(hours: 12);

  /// Zapomene cooldowny i naposledy funkční modely (pro testy).
  void reset() {
    _cooldowns.clear();
    _lastWorking.clear();
  }

  /// Ptá se modelů [models] přes [ask], dokud některý nevrátí použitelnou odpověď.
  ///
  /// [ask] vrátí null, když model odpověděl, ale odpověď se nedá použít: zkusí se další.
  /// Se [startWithLastWorking] jde jako první model, který v téhle řadě odpověděl naposledy.
  /// S [rethrowOtherErrors] chyba, kterou jiný model nevyřeší (např. 400 kvůli tvaru
  /// požadavku), propadne volajícímu, jinak se zkusí další model.
  Future<WaterfallResult<T>> run<T extends Object>(
    List<String> models,
    Future<T?> Function(String model) ask, {
    bool startWithLastWorking = false,
    bool rethrowOtherErrors = false,
  }) async {
    var lastError = '';
    // Modely, které v tomhle volání neodpověděly (timeout, přerušené spojení)
    final unanswered = <String>[];
    final chain = models.join(' ');
    final lastWorking = startWithLastWorking ? _lastWorking[chain] : null;

    for (final model in _cooldowns.order([?lastWorking, ...models])) {
      try {
        final answer = await ask(model);
        if (answer == null) continue;
        _cooldowns.markSuccess(model);
        _lastWorking[chain] = model;
        return ModelAnswer(answer, model);
      } on DioException catch (e) {
        lastError = geminiErrorMessage(e);
        final status = e.response?.statusCode ?? 0;

        switch (classifyGeminiError(e)) {
          case GeminiErrorKind.auth:
            L.e('$task: server odmítl API klíč ($status), další modely nezkouším: $lastError');
            return NoModelAnswer(NoAnswerReason.rejectedKey, lastError);

          case GeminiErrorKind.network:
            L.w('$task: chyba sítě (bez internetu), další modely nezkouším.');
            // Předchozí modely bez odpovědi nejspíš přerušil stejný výpadek sítě, ne server.
            // S cooldownem by se opakovaný rozbor lekce dostal jen na flash-lite (9. 11.).
            unanswered.forEach(_cooldowns.markSuccess);
            return NoModelAnswer(NoAnswerReason.offline, lastError);

          case GeminiErrorKind.notFound:
            _cooldowns.markOverloaded(model, missingModelCooldown);
            L.w('$task: model $model neexistuje (404), dalších ${missingModelCooldown.inHours} h ho nezkouším.');

          case GeminiErrorKind.overloaded:
            if (e.response == null) unanswered.add(model);
            final cooldown = _cooldowns.markFailure(model, e, otherwise: overloadCooldown);
            L.w(isDailyQuotaError(e)
                ? '$task: model $model vyčerpal denní limit, vynechám ho ${cooldown.inHours} h. Zkouším další.'
                : '$task: model $model je přetížený ($status / ${e.type.name}), '
                    'vynechám ho ${cooldown.inMinutes} min. Zkouším další.');

          case GeminiErrorKind.other:
            if (rethrowOtherErrors) {
              L.e('$task: neočekávaná chyba modelu $model ($status): $lastError');
              rethrow;
            }
            L.w('$task: model $model selhal ($status): $lastError. Zkouším další.');
        }
      } catch (e) {
        if (rethrowOtherErrors) {
          L.e('$task: neočekávaná chyba modelu $model', e);
          rethrow;
        }
        lastError = '$e';
        L.w('$task: odpověď modelu $model se nedá použít ($e). Zkouším další.');
      }
    }
    return NoModelAnswer(NoAnswerReason.exhausted, lastError);
  }
}

/// Kdy se obnoví denní kvóta: o půlnoci pacifického času, tedy v 8:00 UTC
/// (v letním čase už v 7:00 UTC, model se pak vynechá o hodinu déle).
DateTime nextDailyQuotaReset(DateTime now) {
  final utc = now.toUtc();
  final today = DateTime.utc(utc.year, utc.month, utc.day, 8);
  return today.isAfter(utc) ? today : today.add(const Duration(days: 1));
}

/// Jak dlouho model po chybě [e] vynechat: při vyčerpaném denním limitu až do jeho obnovy,
/// při minutovém limitu minutu, jinak [otherwise] (přetížení, timeout).
Duration cooldownAfter(DioException e, {required Duration otherwise, DateTime? now}) {
  final at = now ?? DateTime.now();
  if (isDailyQuotaError(e)) return nextDailyQuotaReset(at).difference(at.toUtc());
  if (e.response?.statusCode == 429) return const Duration(minutes: 1);
  return otherwise;
}

/// Sleduje dočasně nedostupné (přetížené) modely.
///
/// Každá kaskáda má vlastní instanci, takže cooldown jednoho typu dotazu
/// (např. TTS) neblokuje modely ostatních služeb.
class ModelCooldownTracker {
  final Map<String, DateTime> _cooldownUntil = {};
  final Map<String, int> _failures = {};

  // Denní kvóta platí pro model v celém projektu: když ji vyčerpá jedna služba,
  // vynechají ho do obnovy kvóty i ostatní (dřív to zkoušely každé 2–3 minuty znovu).
  static final Map<String, DateTime> _dailyQuotaUntil = {};

  /// Modely [candidates] k vyzkoušení, každý jednou a ve stejném pořadí.
  ///
  /// Modely v cooldownu se přeskočí. Pokud jsou v cooldownu všechny, vrátí se celé pořadí.
  List<String> order(Iterable<String> candidates) {
    final ordered = candidates.toSet().toList();
    final now = DateTime.now();
    final available = ordered.where((model) {
      final until = _cooldownUntil[model];
      final quotaUntil = _dailyQuotaUntil[model];
      return (until == null || now.isAfter(until)) && (quotaUntil == null || now.isAfter(quotaUntil));
    }).toList();
    return available.isEmpty ? ordered : available;
  }

  /// Dá modelu cooldown na dobu [duration].
  void markOverloaded(String model, Duration duration) {
    _cooldownUntil[model] = DateTime.now().add(duration);
  }

  /// Model selhal chybou [e]: dostane cooldown podle [cooldownAfter]. Opakované přetížení
  /// bez úspěchu mezi pokusy prodlužuje čekání (×1, ×5, ×20). Vyčerpaný denní limit model
  /// vyřadí ve všech službách až do obnovy kvóty. Vrátí délku cooldownu.
  ///
  /// Selhání během cooldownu čekání neprodlužuje, je to pořád stejné přetížení: dotazy běžely
  /// souběžně. Příprava tří témat naráz jinak model vyřadila na hodinu po pár vteřinách
  /// výpadku a rozbor lekce 46 pak zbyl na nejslabší model.
  Duration markFailure(String model, DioException e, {required Duration otherwise}) {
    final Duration cooldown;
    if (e.response?.statusCode == 429) {
      cooldown = cooldownAfter(e, otherwise: otherwise);
    } else {
      final until = _cooldownUntil[model];
      final sameOverload = until != null && DateTime.now().isBefore(until);
      final failures = sameOverload ? _failures[model] ?? 1 : (_failures[model] ?? 0) + 1;
      _failures[model] = failures;
      final escalated = failures == 1
          ? otherwise
          : failures == 2
              ? otherwise * 5
              : otherwise * 20;
      cooldown = cooldownAfter(e, otherwise: escalated);
    }
    markOverloaded(model, cooldown);
    if (isDailyQuotaError(e)) _dailyQuotaUntil[model] = DateTime.now().add(cooldown);
    return cooldown;
  }

  /// Zruší cooldown modelu, který uspěl.
  void markSuccess(String model) {
    _cooldownUntil.remove(model);
    _failures.remove(model);
  }

  /// Vymaže všechny cooldowny i sdílenou denní kvótu (pro testy).
  void clear() {
    _cooldownUntil.clear();
    _failures.clear();
    _dailyQuotaUntil.clear();
  }
}
