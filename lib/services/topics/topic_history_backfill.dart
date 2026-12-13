import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/config/config_providers.dart';
import '../../core/utils/logger.dart';
import '../../data/data_providers.dart';
import '../gemini/gemini_batch_client.dart';
import '../gemini/gemini_providers.dart';
import '../prompt/system_prompt_builder.dart';
import 'lesson_topics.dart';

/// Jednorázově doplní evidenci témat ze souhrnů starších lekcí.
///
/// Evidence vznikla 21. 11. 2026. Bez doplnění by plánovač v prvních dnech považoval
/// za nové i oblasti, o kterých se mluvilo pořád (práce a IT), a nabízel by je.
///
/// Zařazují se lekce, které v evidenci ještě nejsou, i když už v ní nějaká témata jsou:
/// 24. 11. doplnění selhalo na přetíženém Gemini, o půl hodiny později zapsal svá témata
/// rozbor lekce 39 a neprázdná evidence se pak brala jako hotová. 27 starších lekcí v ní
/// proto do 13. 12. chybělo.
class TopicHistoryBackfill {
  TopicHistoryBackfill(this._ref, {DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final Ref _ref;
  final DateTime Function() _clock;
  Future<void>? _running;
  DateTime? _failedAt;

  /// Klíč v nastavení: doplnění proběhlo (nebo nebylo co doplnit). Číslo verze je v něm
  /// proto, že původní klíč se zapsal i bez doplnění.
  static const String doneKey = 'topic_history_backfill_done_v2';

  /// Kolik nejnovějších lekcí se zařadí.
  static const int sessionLimit = 40;

  /// Jak dlouho po neúspěšném doplnění se nezkouší znovu. Při přetížení Gemini hledalo
  /// doplnění funkční model skoro půl minuty a 24. 11. se zkoušelo před každým klepnutím
  /// na „Náhodné téma“, takže každé nové téma čekalo.
  static const Duration retryPause = Duration(minutes: 30);

  /// Doplní do evidence chybějící lekce, pokud se ještě nedoplňovala. Souběžná volání
  /// počkají na jedno doplnění. Po neúspěchu se [retryPause] nezkouší.
  Future<void> ensure() {
    final failedAt = _failedAt;
    if (failedAt != null && _clock().difference(failedAt) < retryPause) return Future.value();
    return _running ??= _run().whenComplete(() => _running = null);
  }

  Future<void> _run() async {
    try {
      final prefs = _ref.read(sharedPreferencesProvider);
      if (prefs.getBool(doneKey) == true) return;
      final gemini = _ref.read(geminiTopicBackfillClientProvider);
      if (gemini == null) return;

      final repo = _ref.read(topicHistoryRepositoryProvider);
      final recorded = {for (final topic in await repo.getAll()) topic.sessionId};
      final sessions = (await _ref.read(sessionRepositoryProvider).watchAllSessions().first)
          .where((s) {
            final summary = s.topicSummary?.trim() ?? '';
            return summary.isNotEmpty && summary != 'Bez popisu' && !recorded.contains(s.id);
          })
          .take(sessionLimit)
          .toList();
      if (sessions.isEmpty) {
        await prefs.setBool(doneKey, true);
        return;
      }

      final dateFormat = DateFormat('d. M. yyyy');
      final lines = sessions.map((s) => '#${s.id} (${dateFormat.format(s.startedAt)}): ${s.topicSummary!.trim()}');
      L.i('🗂️ V evidenci témat chybí ${sessions.length} lekcí, zařazuji je podle souhrnů...');
      final response = await gemini.sendMessage(
        lines.join('\n'),
        systemPrompt: SystemPromptBuilder.buildTopicBackfillPrompt(),
        responseSchema: SystemPromptBuilder.getTopicBackfillSchema(),
      );

      final byId = {for (final s in sessions) s.id: s};
      var saved = 0;
      final data = jsonDecode(response);
      for (final item in (data is Map ? data['sessions'] as List? : null) ?? const []) {
        if (item is! Map) continue;
        final session = byId[int.tryParse('${item['sessionId']}')];
        if (session == null) continue;
        final topics = parseLessonTopics(item['topics']);
        if (topics.isEmpty) continue;
        await repo.replaceForSession(session.id, session.startedAt, topics);
        saved += topics.length;
      }
      if (saved > 0) {
        L.i('🗂️ Evidence témat doplněna: $saved témat z ${sessions.length} lekcí.');
        await prefs.setBool(doneKey, true);
      } else {
        _failedAt = _clock();
        L.w('🗂️ Doplnění evidence témat vrátilo 0 témat, zkusím to znovu za ${retryPause.inMinutes} min.');
      }
    } on GeminiNetworkException catch (e) {
      // Bez sítě selže hned a nic nestojí: zkusí se při dalším volání, až bude síť zpátky
      L.w('🗂️ Doplnění evidence témat se nepovedlo: $e');
    } catch (e) {
      // Plánovač zatím bere evidenci, jaká je (prázdnou: témata bez nabídky oblastí)
      _failedAt = _clock();
      L.w('🗂️ Doplnění evidence témat se nepovedlo, zkusím to znovu za ${retryPause.inMinutes} min: $e');
    }
  }
}

final topicHistoryBackfillProvider = Provider<TopicHistoryBackfill>(TopicHistoryBackfill.new);
