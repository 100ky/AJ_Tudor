import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:aj_tudor/core/config_providers.dart';
import 'package:aj_tudor/data/data_providers.dart';
import 'package:aj_tudor/data/database/app_database.dart';
import 'package:aj_tudor/data/models/chat_message.dart';
import 'package:aj_tudor/data/models/error_category.dart';
import 'package:aj_tudor/features/drill/grammar_drill_controller.dart';
import 'package:aj_tudor/services/gemini/gemini_batch_client.dart';
import 'package:aj_tudor/services/gemini/gemini_providers.dart';

/// Klient, který na síť nic neposílá: odpovídá podle [reply] a pamatuje si dotazy.
class _FakeClient extends Fake implements GeminiBatchClient {
  final List<({String text, List<ChatMessage> history, String system})> requests = [];
  FutureOr<String> Function() reply = () => _json('Dobře.');

  @override
  Future<String> sendMessage(
    String text, {
    List<ChatMessage> history = const [],
    Map<String, dynamic>? responseSchema,
    String? systemPrompt,
  }) async {
    requests.add((text: text, history: history, system: systemPrompt!));
    return reply();
  }
}

/// Odpověď modelu: text, výsledky vět podle čísel a nové věty.
String _json(String text, {Map<int, bool> results = const {}, List<String> sentences = const []}) => jsonEncode({
      'reply': text,
      'results': [
        for (final MapEntry(:key, :value) in results.entries)
          {'sentence': key, 'student': 'English', 'mistake': '', 'verdict': value ? 'right' : 'wrong'},
      ],
      'newSentences': [for (final czech in sentences) {'english': 'English: $czech', 'czech': czech}],
    });

void main() {
  late _FakeClient client;
  late AppDatabase db;
  late ProviderContainer container;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    client = _FakeClient();
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        geminiDrillClientProvider.overrideWithValue(client),
        databaseProvider.overrideWithValue(db),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  GrammarDrillController drill() => container.read(grammarDrillControllerProvider.notifier);
  GrammarDrillState state() => container.read(grammarDrillControllerProvider);

  /// Přidá lekci s chybami (druh, co student řekl) a počká, až je dril uvidí.
  Future<void> addLesson(List<(ErrorCategory, String)> errors, {int day = 1}) async {
    final startedAt = DateTime(2026, 12, day);
    final id = await db.into(db.sessions).insert(
        SessionsCompanion.insert(startedAt: startedAt, studentWords: const Value(200), tutorWords: const Value(200)));
    for (final (i, (category, said)) in errors.indexed) {
      await db.into(db.errorLogs).insert(ErrorLogsCompanion.insert(
            sessionId: id,
            errorType: 'grammar',
            category: Value(category.id),
            userSaid: said,
            correctForm: 'správně $said',
            explanation: 'protože',
            timestamp: startedAt.add(Duration(minutes: i)),
          ));
    }
  }

  /// Obrazovka drilu sleduje chyby z lekcí, tady ji zastoupí posluchač.
  Future<void> openDrill() async {
    container.listen(drillFocusProvider, (_, _) {});
    await container.read(allErrorLogsProvider.future);
    await container.read(allSessionsProvider.future);
  }

  /// Věta z dřívějšího drilu, kterou student nezvládl a dnes je na řadě.
  Future<void> addDue(String czech, {String focus = 'tense'}) =>
      db.into(db.drillHistory).insert(DrillHistoryCompanion.insert(
          czech: czech, focus: focus, practisedAt: DateTime(2026, 11, 29), nextReviewAt: Value(DateTime(2026, 12, 1))));

  /// Uložené věty a zda se mají vrátit.
  Future<Map<String, bool>> savedSentences() async =>
      {for (final s in await db.select(db.drillHistory).get()) s.czech: s.nextReviewAt != null};

  group('what the drill practises', () {
    test('the most frequent grammar error of the last lessons', () async {
      await addLesson([(ErrorCategory.tense, 'I go yesterday'), (ErrorCategory.czechWord, 'porce'), (ErrorCategory.czechWord, 'pánev')]);
      await addLesson([(ErrorCategory.preposition, 'in this moment'), (ErrorCategory.preposition, 'videos at YouTube')], day: 5);
      await openDrill();

      await drill().startDrill();

      final focus = container.read(drillFocusProvider)!;
      expect(focus.label, 'Předložky');
      expect(focus.errors.map((e) => e.userSaid), ['videos at YouTube', 'in this moment']);
      expect(client.requests.single.system, contains('CO DRIL PROCVIČUJE: **Předložky**'));
      expect(client.requests.single.text, isNot(contains('I go yesterday')));
      expect(state().messages.first.text, 'Procvičit moje chyby: Předložky');
    });

    test('every round explains the rule on another error of the student', () async {
      await addLesson([(ErrorCategory.preposition, 'in this moment'), (ErrorCategory.preposition, 'videos at YouTube')]);
      await openDrill();

      await drill().startDrill();
      await drill().nextRound();
      await drill().nextRound();

      final [first, second, third] = [for (final request in client.requests) request.text];
      const error = '„videos at YouTube“ → „správně videos at YouTube“ (protože)';
      expect([first, second].where((text) => text.contains(error)), hasLength(1));
      expect([first, second].where((text) => text.contains('„in this moment“')), hasLength(1));
      expect(third, contains('pravidlo znovu nevysvětluj'));
    });

    test('older lessons decide when the last ones have no grammar error', () async {
      await addLesson([(ErrorCategory.tense, 'I go yesterday')]);
      for (var day = 2; day <= 6; day++) {
        await addLesson([], day: day);
      }
      await openDrill();

      expect(container.read(drillFocusProvider)!.label, 'Čas slovesa');
    });

    test('without any recorded error the tutor picks common grammar', () async {
      await openDrill();
      await drill().startDrill();

      expect(container.read(drillFocusProvider), isNull);
      expect(client.requests.single.system, contains('CO DRIL PROCVIČUJE: **Běžná gramatika**'));
      expect(state().messages.first.text, 'Procvičit téma: Běžná gramatika');
    });

    test('a topic picked by the student replaces the errors as the goal', () async {
      await addLesson([(ErrorCategory.tense, 'I go yesterday'), (ErrorCategory.czechWord, 'porce')]);
      await openDrill();

      await drill().startDrill('Podmínkové věty');

      expect(state().messages.first.text, 'Procvičit téma: Podmínkové věty');
      final request = client.requests.single;
      expect(request.system, contains('CO DRIL PROCVIČUJE: **Podmínkové věty**'));
      for (final said in ['I go yesterday', 'porce']) {
        expect('${request.system}${request.text}', isNot(contains(said)));
      }
    });
  });

  group('the conversation', () {
    test('the model knows the sentences it assigned and everything said since', () async {
      client.reply = () => _json('Minulý čas má koncovku -ed.', sentences: ['Včera pršelo.', 'Přišla pozdě.']);
      await drill().startDrill();
      final assignment = client.requests.single.text;
      client.reply = () => _json('Správně!', results: {2: true});
      await drill().send('She came late.');
      client.reply = () => _json('Pršet je **rain**.');
      await drill().send('Jak se řekne pršet?');

      final last = client.requests.last;
      expect(last.history.map((m) => m.isUser), [true, false, true, false]);
      expect(last.history[0].text, assignment);
      expect(last.history[1].text, contains('Včera pršelo.'));
      // Podle svého řešení by model odmítal jiné správné překlady
      expect(last.history[1].text, isNot(contains('English')));
      expect(last.history[2].text, 'She came late.');
      expect(last.history[3].text, contains('Správně!'));
      expect(last.text, 'Jak se řekne pršet?');
      expect(last.system, contains('1. Včera pršelo. (čeká na překlad)\n2. Přišla pozdě. (přeložená správně)'));
    });

    test('the student sees numbered sentences and the next one after every answer', () async {
      client.reply = () => _json('Pravidlo.', sentences: ['Včera pršelo.', 'Přišla pozdě.']);
      await drill().startDrill();
      expect(state().messages.last.text, 'Pravidlo.\n\nPřelož do angličtiny:\n1. Včera pršelo.\n2. Přišla pozdě.');

      client.reply = () => _json('Správně!', results: {1: true});
      await drill().send('It rained yesterday.');
      expect(state().messages.last.text, 'Správně!\n\nNa řadě:\n2. Přišla pozdě.');
      expect(state().allAnswered, isFalse);

      client.reply = () => _json('Taky správně!', results: {2: true});
      await drill().send('She came late.');
      expect(state().messages.last.text, 'Taky správně!');
      expect(state().allAnswered, isTrue);
      expect(state().isLoading, isFalse);
    });

    test('more sentences continue the same drill with the next numbers', () async {
      client.reply = () => _json('Pravidlo.', sentences: ['Včera pršelo.']);
      await drill().startDrill();
      client.reply = () => _json('Správně!', results: {1: true});
      await drill().send('It rained yesterday.');
      // Výsledek z minulého kola, který model zopakuje, nové věty nezahodí
      client.reply = () => _json('Jdeme dál.', results: {1: false}, sentences: ['Přišla pozdě.', 'Včera pršelo.']);
      await drill().nextRound();

      expect(client.requests.last.text, contains('Další kolo.'));
      expect(client.requests.last.history, hasLength(4));
      // Věta, která už v drilu byla, se podruhé nezadá
      expect(state().messages.last.text, 'Jdeme dál.\n\nPřelož do angličtiny:\n2. Přišla pozdě.');
      expect(state().messages[state().messages.length - 2].text, 'Další věty');
      expect(state().sentences.map((s) => s.correct), [true, null]);
    });

    test('a round that got no answer is still a round when it is sent again', () async {
      client.reply = () => _json('Pravidlo.', sentences: ['Včera pršelo.']);
      await drill().startDrill();
      client.reply = () => _json('Správně!', results: {1: true}, sentences: ['Přišla pozdě.']);
      await drill().send('It rained yesterday.');
      expect(state().allAnswered, isTrue);

      for (final again in [() => drill().retry(), () => drill().send('Haló?')]) {
        client.reply = () => throw Exception('offline');
        await drill().nextRound();
        final before = state().sentences.length;
        client.reply = () => _json('Jdeme dál.', results: {1: true}, sentences: ['Věta $before.']);
        await again();
        expect(state().sentences.last.czech, 'Věta $before.');
      }
    });

    test('a message that got no answer reaches the model with the next one', () async {
      client.reply = () => _json('Pravidlo.', sentences: ['Včera pršelo.']);
      await drill().startDrill();
      client.reply = () => throw Exception('offline');
      await drill().send('It rained yesterday.');

      expect(state().isLoading, isFalse);
      expect(state().messages.last.isUser, isFalse);
      expect(state().messages.last.text, 'Chyba při komunikaci: offline');

      client.reply = () => _json('Správně!', results: {1: true});
      await drill().send('Haló?');
      expect(client.requests.last.text, 'It rained yesterday.\n\nHaló?');
      // Hláška o chybě do konverzace pro model nepatří
      expect(client.requests.last.history, hasLength(2));
      expect(state().allAnswered, isTrue);
    });

    test('a message that got no answer can be sent again', () async {
      client.reply = () => _json('Pravidlo.', sentences: ['Včera pršelo.']);
      await drill().startDrill();
      await drill().retry(); // není co opakovat
      expect(client.requests, hasLength(1));

      client.reply = () => throw Exception('offline');
      await drill().send('It rained yesterday.');
      expect(state().canRetry, isTrue);

      client.reply = () => _json('Správně!', results: {1: true});
      await drill().retry();
      expect(client.requests.last.text, 'It rained yesterday.');
      expect(client.requests.last.history, hasLength(2));
      expect(state().canRetry, isFalse);
      expect(state().messages.map((m) => m.text).skip(2), ['It rained yesterday.', 'Správně!']);
    });

    test('nothing is sent while the tutor is answering', () async {
      final answer = Completer<String>();
      client.reply = () => answer.future;
      final first = drill().send('I have been there.');
      await drill().send('Haló?');
      await drill().nextRound();
      await drill().startDrill();

      answer.complete(_json('Správně!'));
      await first;
      expect(client.requests, hasLength(1));
      expect(state().messages.map((m) => m.text), ['I have been there.', 'Správně!']);
    });

    test('an answer that comes after a restart is thrown away', () async {
      final late = Completer<String>();
      client.reply = () => _json('Pravidlo.', sentences: ['Včera pršelo.']);
      await drill().startDrill();
      client.reply = () => late.future;
      final pending = drill().send('It rains yesterday.');
      drill().reset();
      late.complete(_json('Špatně.', results: {1: false}));
      await pending;

      expect(state().messages, isEmpty);
      expect(state().isLoading, isFalse);
      expect(await savedSentences(), isEmpty);
    });

    test('the student reads the message about a wrong key, but not broken JSON', () async {
      client.reply = () => '🔑 Neplatný API klíč. Zkontroluj ho v Nastavení.';
      await drill().startDrill();
      expect(state().messages.last.text, '🔑 Neplatný API klíč. Zkontroluj ho v Nastavení.');

      client.reply = () => '{"reply": "Uř';
      await drill().startDrill();
      expect(state().messages.last.text, 'Odpověď tutora se nepodařilo přečíst.');
    });

    test('the student reads why the tutor cannot answer', () async {
      client.reply = () => throw const GeminiOverloadedException('503');
      await drill().startDrill();
      expect(state().messages.last.text, 'Všechny modely jsou teď přetížené. Zkus to za chvíli znovu.');

      client.reply = () => throw const GeminiNetworkException();
      await drill().retry();
      expect(state().messages.last.text, 'Bez připojení k internetu tutor neodpoví.');
    });
  });

  group('sentences that come back', () {
    test('a failed sentence is saved for later, the first try decides', () async {
      await addLesson([(ErrorCategory.tense, 'I go yesterday')]);
      await openDrill();
      client.reply = () => _json('Pravidlo.', sentences: ['Včera pršelo.', 'Přišla pozdě.']);
      await drill().startDrill();

      client.reply = () => _json('Skoro, **It rained yesterday.**', results: {1: false});
      await drill().send('It rains yesterday.');
      client.reply = () => _json('Teď je to správně!', results: {1: true, 2: true, 7: false});
      await drill().send('It rained yesterday. She came late.');

      expect(await savedSentences(), {'Včera pršelo.': true, 'Přišla pozdě.': false});
      expect((await db.select(db.drillHistory).get()).map((s) => s.focus), ['tense', 'tense']);
      expect(state().sentences.map((s) => s.correct), [false, true]);
    });

    test('returned sentences come first, the model adds only the rest', () async {
      await addLesson([(ErrorCategory.preposition, 'in this moment')]);
      await openDrill();
      await addDue('Včera pršelo.');
      await addDue('Mám videa na YouTube.', focus: 'preposition');
      await addDue('Přišla pozdě.');
      client.reply = () => _json('Pravidlo.', sentences: ['V pondělí pracuju.']);

      await drill().startDrill();

      final request = client.requests.single.text;
      expect(request, contains('počet: 1.'));
      expect(request, contains('1. Včera pršelo. (procvičuje: Čas slovesa, čeká na překlad)'));
      expect(request, contains('2. Mám videa na YouTube. (čeká na překlad)'));
      expect(request, isNot(contains('Přišla pozdě.')));
      expect(state().messages.last.text,
          'Pravidlo.\n\nPřelož znovu věty z minula:\n1. Včera pršelo.\n2. Mám videa na YouTube.\n\nA nové:\n3. V pondělí pracuju.');

      // Zvládnutá věta se už nevrátí, nezvládnutá ano
      client.reply = () => _json('První máš dobře.', results: {1: true, 2: false});
      await drill().send('It rained yesterday. I have videos at YouTube.');
      expect(await savedSentences(), {'Včera pršelo.': false, 'Mám videa na YouTube.': true, 'Přišla pozdě.': true});
    });

    test('the model knows the sentences of the past drills, so it does not assign them again', () async {
      client.reply = () => _json('Pravidlo.', sentences: ['Včera pršelo.']);
      await drill().startDrill();
      expect(client.requests.last.system, isNot(contains('VĚTY Z MINULÝCH DRILŮ:')));
      client.reply = () => _json('Správně!', results: {1: true});
      await drill().send('It rained yesterday.');

      // Věta z téhož drilu je v seznamu „v tomhle drilu“, mezi minulými by byla podruhé
      client.reply = () => _json('Jdeme dál.', sentences: ['Přišla pozdě.']);
      await drill().nextRound();
      expect(client.requests.last.system, isNot(contains('VĚTY Z MINULÝCH DRILŮ:')));

      await drill().startDrill();
      expect(client.requests.last.system, contains('VĚTY Z MINULÝCH DRILŮ:\n- Včera pršelo.\n'));
    });

    test('a picked topic brings back only its own sentences', () async {
      await addDue('Včera pršelo.');
      await addDue('Kdybych měl čas, přijdu.', focus: 'Podmínkové věty');

      await drill().startDrill('Podmínkové věty');

      expect(state().sentences.map((s) => s.czech), ['Kdybych měl čas, přijdu.']);
    });

    test('a round that got no answer keeps the returned sentences for the next try', () async {
      await addDue('Včera pršelo.');
      client.reply = () => throw Exception('offline');
      await drill().startDrill();
      expect(state().sentences, isEmpty);

      client.reply = () => _json('Pravidlo.', sentences: ['Přišla pozdě.']);
      await drill().retry();
      expect(client.requests.last.text, client.requests.first.text);
      expect(client.requests.last.history, isEmpty);
      expect(state().sentences.map((s) => s.czech), ['Včera pršelo.', 'Přišla pozdě.']);
    });

    test('the drill works even when the sentences cannot be loaded', () async {
      await db.customStatement('DROP TABLE drill_history');
      client.reply = () => _json('Pravidlo.', sentences: ['Včera pršelo.']);
      await drill().startDrill();
      client.reply = () => _json('Špatně.', results: {1: false});
      await drill().send('It rains yesterday.');

      expect(state().allAnswered, isTrue);
    });
  });
}
