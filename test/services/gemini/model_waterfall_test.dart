import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:aj_tudor/services/gemini/model_waterfall.dart';
import '../../helpers/fake_gemini.dart';

void main() {
  tearDown(() => ModelCooldownTracker().clear()); // denní kvótu sdílí všechny instance

  group('ModelWaterfall', () {
    late ModelWaterfall waterfall;
    late List<String> asked;

    setUp(() {
      waterfall = ModelWaterfall('Test', overloadCooldown: const Duration(minutes: 2));
      asked = [];
    });

    /// Zeptá se modelů a, b, c. [replies] určuje, co který vrátí (null = odpověď se nedá
    /// použít) nebo jakou chybu vyhodí.
    Future<WaterfallResult<String>> run(
      Map<String, Object?> replies, {
      bool startWithLastWorking = false,
      bool rethrowOtherErrors = false,
    }) {
      asked.clear();
      return waterfall.run(
        ['a', 'b', 'c'],
        (model) async {
          asked.add(model);
          final reply = replies[model];
          if (reply is Exception) throw reply;
          return reply as String?;
        },
        startWithLastWorking: startWithLastWorking,
        rethrowOtherErrors: rethrowOtherErrors,
      );
    }

    Matcher answer(String value, {required String from}) => isA<ModelAnswer<String>>()
        .having((r) => r.value, 'value', value)
        .having((r) => r.model, 'model', from);

    Matcher noAnswer(NoAnswerReason reason) =>
        isA<NoModelAnswer<String>>().having((r) => r.reason, 'reason', reason);

    test('the first model that answers wins, the others are not asked', () async {
      expect(await run({'a': 'ahoj', 'b': 'nazdar'}), answer('ahoj', from: 'a'));
      expect(asked, ['a']);
    });

    test('an unusable answer asks the next model', () async {
      expect(await run({'a': null, 'b': 'nazdar'}), answer('nazdar', from: 'b'));
      expect(asked, ['a', 'b']);
    });

    test('overloaded models are skipped for a while', () async {
      // I 502 a 504: dřív platily za neočekávanou chybu a kaskáda na nich skončila
      for (final status in [429, 500, 502, 503, 504]) {
        waterfall.reset();
        expect(await run({'a': httpError(status), 'b': 'nazdar'}), answer('nazdar', from: 'b'), reason: '$status');
        expect(asked, ['a', 'b']);

        await run({'a': 'ahoj', 'b': 'nazdar'});
        expect(asked, ['b'], reason: '$status');
      }
    });

    test('a model that does not exist is skipped as well', () async {
      expect(await run({'a': httpError(404), 'b': 'nazdar'}), answer('nazdar', from: 'b'));

      await run({'b': 'nazdar'});
      expect(asked, ['b']);
    });

    test('a rejected API key stops at once', () async {
      expect(await run({'a': httpError(403), 'b': 'nazdar'}), noAnswer(NoAnswerReason.rejectedKey));
      expect(asked, ['a']);
    });

    test('without network the other models are not asked and none is punished', () async {
      // Model a neodpověděl nejspíš kvůli stejnému výpadku (9. 11. se pak opakovaný rozbor
      // lekce dostal jen na flash-lite)
      final result = await run({
        'a': noResponseError(DioExceptionType.receiveTimeout),
        'b': noResponseError(DioExceptionType.connectionError),
        'c': 'čau',
      });
      expect(result, noAnswer(NoAnswerReason.offline));
      expect(asked, ['a', 'b']);

      await run({'a': 'ahoj'});
      expect(asked, ['a']);
    });

    test('other errors ask the next model, or reach the caller on request', () async {
      final badRequest = httpError(400, data: {
        'error': {'message': 'Invalid schema'}
      });
      expect(await run({'a': badRequest, 'b': 'nazdar'}), answer('nazdar', from: 'b'));
      expect(await run({'a': const FormatException('JSON'), 'b': 'nazdar'}), answer('nazdar', from: 'b'));

      await expectLater(run({'a': badRequest, 'b': 'nazdar'}, rethrowOtherErrors: true), throwsA(badRequest));
      expect(asked, ['a']);
      await expectLater(
        run({'a': const FormatException('JSON'), 'b': 'nazdar'}, rethrowOtherErrors: true),
        throwsFormatException,
      );
    });

    test('when nobody answers, the last error is reported and all are asked next time', () async {
      final result = await run({
        'a': httpError(503),
        'b': httpError(503),
        'c': httpError(503, data: {
          'error': {'message': 'The model is overloaded.'}
        }),
      });
      expect(result, noAnswer(NoAnswerReason.exhausted));
      expect((result as NoModelAnswer).lastError, 'The model is overloaded.');

      await run({'c': 'čau'});
      expect(asked, ['a', 'b', 'c']);
    });

    test('starts with the last working model only on request', () async {
      await run({'b': 'nazdar'});

      await run({'a': 'ahoj', 'b': 'nazdar'}, startWithLastWorking: true);
      expect(asked, ['b']);
      await run({'a': 'ahoj', 'b': 'nazdar'});
      expect(asked, ['a']);
    });

    test('the last working model is remembered for each chain separately', () async {
      Future<void> ask(List<String> models) => waterfall.run(models, (model) async {
            asked.add(model);
            return 'odpověď';
          }, startWithLastWorking: true);

      await ask(['b']);
      await ask(['a', 'b']);
      await ask(['b', 'a']);
      expect(asked, ['b', 'a', 'b']);
    });

    test('reset forgets the cooldowns and the last working models', () async {
      await run({'a': httpError(503), 'b': 'nazdar'});
      waterfall.reset();

      await run({'a': 'ahoj', 'b': 'nazdar'}, startWithLastWorking: true);
      expect(asked, ['a']);
    });
  });

  group('ModelCooldownTracker', () {
    late ModelCooldownTracker tracker;

    setUp(() => tracker = ModelCooldownTracker());

    test('keeps candidate order and removes duplicates', () {
      expect(tracker.order(['a', 'b', 'a', 'c']), ['a', 'b', 'c']);
    });

    test('skips models in cooldown', () {
      tracker.markOverloaded('a', const Duration(minutes: 3));
      expect(tracker.order(['a', 'b', 'c']), ['b', 'c']);
    });

    test('returns every model when all of them are in cooldown', () {
      tracker.markOverloaded('a', const Duration(minutes: 3));
      tracker.markOverloaded('b', const Duration(minutes: 3));
      expect(tracker.order(['a', 'b']), ['a', 'b']);
    });

    test('expired cooldown makes the model available again', () {
      tracker.markOverloaded('a', const Duration(seconds: -1));
      expect(tracker.order(['a', 'b']), ['a', 'b']);
    });

    test('markSuccess clears the cooldown', () {
      tracker.markOverloaded('a', const Duration(minutes: 3));
      tracker.markSuccess('a');
      expect(tracker.order(['a', 'b']), ['a', 'b']);
    });

    test('clear resets cooldowns', () {
      tracker.markOverloaded('a', const Duration(minutes: 3));
      tracker.clear();
      expect(tracker.order(['a', 'b']), ['a', 'b']);
    });

    test('repeated overload failures escalate cooldown and markSuccess resets the streak', () {
      final overload = httpError(503);
      const base = Duration(minutes: 3);
      // Další pokus přijde na řadu, až cooldown z předchozího vyprší
      Duration failAgain() {
        tracker.markOverloaded('a', const Duration(seconds: -1));
        return tracker.markFailure('a', overload, otherwise: base);
      }

      expect(tracker.markFailure('a', overload, otherwise: base), const Duration(minutes: 3));
      expect(failAgain(), const Duration(minutes: 15));
      expect(failAgain(), const Duration(minutes: 60));
      expect(failAgain(), const Duration(minutes: 60));

      tracker.markSuccess('a');
      expect(tracker.markFailure('a', overload, otherwise: base), const Duration(minutes: 3));
    });

    test('requests that fail at the same time count as one overload', () {
      // Při startu se připravují tři témata naráz. V lekci 46 všechna narazila na stejné
      // krátké přetížení, model dostal hodinu a rozbor lekce zbyl na nejslabší.
      final overload = httpError(503);
      const base = Duration(minutes: 3);

      expect(tracker.markFailure('a', overload, otherwise: base), base);
      expect(tracker.markFailure('a', overload, otherwise: base), base);
      expect(tracker.markFailure('a', overload, otherwise: base), base);

      // Když selže i po vypršení, je to druhé přetížení, ne čtvrté
      tracker.markOverloaded('a', const Duration(seconds: -1));
      expect(tracker.markFailure('a', overload, otherwise: base), base * 5);
    });
  });

  group('vyčerpaný denní limit (bezplatná úroveň)', () {
    final daily = quotaError(daily: true);
    final perMinute = quotaError(daily: false);

    test('kvóta se obnovuje o půlnoci pacifického času (8:00 UTC)', () {
      expect(nextDailyQuotaReset(DateTime.utc(2026, 11, 6, 7, 30)), DateTime.utc(2026, 11, 6, 8));
      expect(nextDailyQuotaReset(DateTime.utc(2026, 11, 6, 15)), DateTime.utc(2026, 11, 7, 8));
    });

    test('model s vyčerpaným denním limitem se vynechá až do obnovy, minutový jen na minutu', () {
      final now = DateTime.utc(2026, 11, 6, 15);
      expect(cooldownAfter(daily, otherwise: const Duration(minutes: 3), now: now), const Duration(hours: 17));
      expect(cooldownAfter(perMinute, otherwise: const Duration(minutes: 3), now: now), const Duration(minutes: 1));
      expect(
        cooldownAfter(httpError(503), otherwise: const Duration(minutes: 3), now: now),
        const Duration(minutes: 3),
      );
    });

    test('vyčerpaný denní limit platí pro všechny služby, přetížení jen pro tu jednu', () {
      // Dřív si ho každá služba zkoušela znovu po 2–3 minutách
      final transcription = ModelCooldownTracker();
      final translation = ModelCooldownTracker();
      transcription.markFailure('gemini-3.6-flash', daily, otherwise: const Duration(minutes: 2));
      expect(translation.order(['gemini-3.6-flash', 'gemini-3.5-flash-lite']), ['gemini-3.5-flash-lite']);

      transcription.markFailure('gemini-3.5-flash-lite', httpError(503), otherwise: const Duration(minutes: 2));
      expect(translation.order(['gemini-3.5-flash-lite', 'gemini-3.1-flash-lite']),
          ['gemini-3.5-flash-lite', 'gemini-3.1-flash-lite']);
    });
  });
}
