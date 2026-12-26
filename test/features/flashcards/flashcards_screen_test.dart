import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:aj_tudor/core/app_theme.dart';
import 'package:aj_tudor/data/database/app_database.dart';
import 'package:aj_tudor/data/repositories/session_repository.dart';
import 'package:aj_tudor/features/flashcards/flashcards_screen.dart';
import 'package:aj_tudor/core/config_providers.dart';
import 'package:aj_tudor/data/data_providers.dart';
import 'package:aj_tudor/services/gemini/card_answer_judge.dart';
import 'package:aj_tudor/services/gemini/gemini_providers.dart';
import 'package:aj_tudor/services/gemini/gemini_batch_client.dart';
import 'package:aj_tudor/services/gemini/gemini_tts_service.dart';

class MockGeminiTtsService extends Mock implements GeminiTtsService {}
class MockGeminiBatchClient extends Mock implements GeminiBatchClient {}
class MockCardAnswerJudge extends Mock implements CardAnswerJudge {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late SessionRepository repo;
  late SharedPreferences prefs;
  late MockGeminiTtsService mockTts;
  late MockGeminiBatchClient mockBatchClient;
  late MockCardAnswerJudge mockJudge;

  When<Future<CardAnswerVerdict?>> onJudge() => when(() => mockJudge.judge(
        czech: any(named: 'czech'),
        english: any(named: 'english'),
        answer: any(named: 'answer'),
        sentence: any(named: 'sentence'),
        explanation: any(named: 'explanation'),
      ));

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repo = SessionRepository(db);
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    mockTts = MockGeminiTtsService();
    mockBatchClient = MockGeminiBatchClient();
    mockJudge = MockCardAnswerJudge();
    onJudge().thenAnswer((_) async => null);

    when(() => mockTts.speak(any())).thenAnswer((_) async => true);
    when(() => mockBatchClient.sendMessage(any())).thenAnswer((_) async => 'Český překlad');
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> drainTimers(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  }

  void configureViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<void> typeAnswer(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.pump();
    await tester.tap(find.byTooltip('Odeslat odpověď'));
    await tester.pumpAndSettle();
  }

  Future<void> giveUp(WidgetTester tester) async {
    await tester.tap(find.text('Nevím – ukázat řešení'));
    await tester.pumpAndSettle();
  }

  Widget buildTestWidget() {
    return ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        databaseProvider.overrideWithValue(db),
        sessionRepositoryProvider.overrideWithValue(repo),
        geminiTtsServiceProvider.overrideWithValue(mockTts),
        geminiBatchClientProvider.overrideWithValue(mockBatchClient),
        cardAnswerJudgeProvider.overrideWithValue(mockJudge),
      ],
      child: MaterialApp(
        theme: AppTheme.darkTheme,
        home: const FlashcardsScreen(),
      ),
    );
  }

  group('FlashcardsScreen Widget Tests', () {
    testWidgets('renders empty state when there are no flashcards in database',
        (WidgetTester tester) async {
      configureViewport(tester);
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      expect(find.text('Žádné kartičky k procvičení'), findsOneWidget);
      expect(find.text('Zkontrolovat nové chyby z konverzací'), findsOneWidget);

      await drainTimers(tester);
    });

    testWidgets('renders front of due flashcard with progress header',
        (WidgetTester tester) async {
      configureViewport(tester);
      final now = DateTime.now();
      await db.into(db.flashcards).insert(
            FlashcardsCompanion.insert(
              frontText: 'Včera jsem šel do kina na nový film.',
              backText: 'Yesterday I went to the cinema to see a new movie.',
              explanation: 'Použijeme minulý čas (went) namísto přítomného (go).',
              nextReviewAt: now.subtract(const Duration(hours: 1)),
              createdAt: now.subtract(const Duration(days: 1)),
            ),
          );

      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      // Progress header
      expect(find.text('Kartička 1 z 1'), findsOneWidget);

      // Front card content
      expect(find.text('Včera jsem šel do kina na nový film.'), findsOneWidget);

      // Bez pokusu o odpověď není tlačítko pro otočení, jen odpověď nebo „Nevím“
      expect(find.text('Zobrazit řešení'), findsNothing);
      expect(find.byType(TextField), findsOneWidget);
      expect(find.text('Nevím – ukázat řešení'), findsOneWidget);

      await drainTimers(tester);
    });

    testWidgets('flips card to reveal back text and SRS rating buttons',
        (WidgetTester tester) async {
      configureViewport(tester);
      final now = DateTime.now();
      await db.into(db.flashcards).insert(
            FlashcardsCompanion.insert(
              frontText: 'Mám opravdu velký hlad.',
              backText: 'I am really very hungry.',
              explanation: 'V angličtině se používá sloveso to be.',
              nextReviewAt: now.subtract(const Duration(hours: 1)),
              createdAt: now.subtract(const Duration(days: 1)),
            ),
          );

      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      // Napsaná odpověď otočí kartičku
      await typeAnswer(tester, 'I am very hungry');

      // Back card content
      expect(find.text('Správné řešení'), findsOneWidget);
      expect(find.text('I am really very hungry.'), findsOneWidget);
      expect(find.text('I am very hungry'), findsOneWidget);
      expect(find.text('Skoro stejně jako na kartičce'), findsOneWidget);
      // Bez posudku rozhodne podobnost, 70 % doporučí „Dobré“
      expect(find.text('Zvýrazněná volba odpovídá tvé odpovědi.'), findsOneWidget);

      // SRS rating buttons
      expect(find.text('Znovu'), findsOneWidget);
      expect(find.text('Těžké'), findsOneWidget);
      expect(find.text('Dobré'), findsOneWidget);
      expect(find.text('Snadné'), findsOneWidget);

      await drainTimers(tester);
    });

    Future<void> addCard({required String front, required String back, String? sentence, int hoursAgo = 1}) {
      final now = DateTime.now();
      return db.into(db.flashcards).insert(
            FlashcardsCompanion.insert(
              frontText: front,
              backText: back,
              explanation: 'Vysvětlení.',
              sourceSentence: Value(sentence),
              nextReviewAt: now.subtract(Duration(hours: hoursAgo)),
              createdAt: now.subtract(const Duration(days: 1)),
            ),
          );
    }

    testWidgets('front shows where the expression belongs and does not reveal it',
        (WidgetTester tester) async {
      configureViewport(tester);
      await addCard(front: 'pracovat na', back: 'work on', sentence: 'Today I am working on apps.');

      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      expect(find.text('pracovat na'), findsOneWidget);
      expect(find.text('Today I am _____ apps.'), findsOneWidget);

      await drainTimers(tester);
    });

    testWidgets('a typed synonym is confirmed as correct instead of a mistake',
        (WidgetTester tester) async {
      configureViewport(tester);
      await addCard(front: 'počítač', back: 'PC', sentence: 'They copy the data to a PC.');
      final verdict = Completer<CardAnswerVerdict?>();
      onJudge().thenAnswer((_) => verdict.future);

      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();
      await typeAnswer(tester, 'computer');

      // Rub se ukáže hned, posudek dorazí později a do té doby se nic nedoporučuje
      expect(find.text('PC'), findsOneWidget);
      expect(find.text('Zjišťuji, jestli to jde říct i takhle…'), findsOneWidget);
      expect(find.text('Zvýrazněná volba odpovídá tvé odpovědi.'), findsNothing);

      verdict.complete(CardAnswerVerdict.correct);
      await tester.pumpAndSettle();
      expect(find.text('Taky správně'), findsOneWidget);
      expect(find.text('computer'), findsOneWidget);
      expect(find.text('Zvýrazněná volba odpovídá tvé odpovědi.'), findsOneWidget);
      verify(() => mockJudge.judge(
            czech: 'počítač',
            english: 'PC',
            answer: 'computer',
            sentence: 'They copy the data to a _____.',
            explanation: 'Vysvětlení.',
          )).called(1);

      await drainTimers(tester);
    });

    testWidgets('a verdict that comes after the rating does not touch the next card',
        (WidgetTester tester) async {
      configureViewport(tester);
      await addCard(front: 'počítač', back: 'PC', hoursAgo: 2);
      await addCard(front: 'uniknout', back: 'escape');
      final verdict = Completer<CardAnswerVerdict?>();
      onJudge().thenAnswer((_) => verdict.future);

      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();
      await typeAnswer(tester, 'computer');
      await tester.tap(find.text('Dobré'));
      await tester.pumpAndSettle();
      expect(find.text('uniknout'), findsOneWidget);

      verdict.complete(CardAnswerVerdict.correct);
      await tester.pumpAndSettle();
      expect(find.text('uniknout'), findsOneWidget);
      expect(find.text('Nevím – ukázat řešení'), findsOneWidget, reason: 'na kartičku se ještě neodpovědělo');

      await drainTimers(tester);
    });

    testWidgets('back shows a generated explanation and underlines the phrase in the sentence',
        (WidgetTester tester) async {
      configureViewport(tester);
      when(() => mockBatchClient.sendMessage(any()))
          .thenAnswer((_) async => 'Věnovat pozornost; pojí se s předložkou to.');
      final now = DateTime.now();
      final id = await db.into(db.flashcards).insert(
            FlashcardsCompanion.insert(
              frontText: 'dávat pozor',
              backText: 'pay attention',
              explanation: 'Z věty tutora: "You should pay attention to details."',
              sourceSentence: const Value('You should pay attention to details.'),
              nextReviewAt: now.subtract(const Duration(hours: 1)),
              createdAt: now.subtract(const Duration(days: 1)),
            ),
          );

      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();
      await giveUp(tester);

      expect(find.text('Proč'), findsOneWidget);
      expect(find.text('NÁPOVĚDA A VYSVĚTLENÍ:'), findsNothing);
      expect(find.text('Věnovat pozornost; pojí se s předložkou to.'), findsOneWidget);

      // Vysvetleni se ulozi, pristi opakovani uz Gemini nevola
      final stored = await (db.select(db.flashcards)..where((f) => f.id.equals(id))).getSingle();
      expect(stored.explanation, 'Věnovat pozornost; pojí se s předložkou to.');

      final sentence = tester.widget<RichText>(find.byWidgetPredicate((w) =>
          w is RichText && w.text.toPlainText().startsWith('Z hovoru:')));
      expect(sentence.text.toPlainText(), 'Z hovoru: „You should pay attention to details.“');
      final underlined = <String>[];
      sentence.text.visitChildren((span) {
        if (span is TextSpan && span.style?.decoration == TextDecoration.underline) {
          underlined.add(span.text ?? '');
        }
        return true;
      });
      expect(underlined, ['pay attention']);

      await drainTimers(tester);
    });

    testWidgets('plays TTS pronunciation when speaker button is tapped on back card',
        (WidgetTester tester) async {
      configureViewport(tester);
      final now = DateTime.now();
      await db.into(db.flashcards).insert(
            FlashcardsCompanion.insert(
              frontText: 'Přelož: Dobré ráno',
              backText: 'Good morning',
              explanation: 'Základní pozdrav.',
              nextReviewAt: now.subtract(const Duration(hours: 1)),
              createdAt: now.subtract(const Duration(days: 1)),
            ),
          );

      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      await giveUp(tester);

      // Find speaker icon
      final speakerButton = find.byTooltip('Přehrát rodilou výslovnost (Gemini TTS)');
      expect(speakerButton, findsOneWidget);

      await tester.tap(speakerButton);
      await tester.pumpAndSettle();

      verify(() => mockTts.speak('Good morning')).called(1);

      await drainTimers(tester);
    });

    testWidgets('reviews flashcard and transitions to session completed state',
        (WidgetTester tester) async {
      configureViewport(tester);
      final now = DateTime.now();
      await db.into(db.flashcards).insert(
            FlashcardsCompanion.insert(
              frontText: 'Přelož: Děkuji',
              backText: 'Thank you',
              explanation: 'Poděkování.',
              nextReviewAt: now.subtract(const Duration(hours: 1)),
              createdAt: now.subtract(const Duration(days: 1)),
            ),
          );

      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      await typeAnswer(tester, 'Thank you');

      // Rate card as "Dobré"
      await tester.tap(find.text('Dobré'));
      await tester.pumpAndSettle();

      // Session should now be completed
      expect(find.text('Skvělá práce! Relace dokončena'), findsOneWidget);
      expect(find.text('Všechny kartičky z této studijní dávky máš úspěšně procvičené.'), findsOneWidget);

      await drainTimers(tester);
    });

    testWidgets('session completed state renders without overflow on narrow screen (360dp)',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final now = DateTime.now();
      await db.into(db.flashcards).insert(
            FlashcardsCompanion.insert(
              frontText: 'Jedna',
              backText: 'One',
              explanation: 'Číslovka 1.',
              nextReviewAt: now.subtract(const Duration(hours: 1)),
              createdAt: now.subtract(const Duration(days: 1)),
            ),
          );
      await db.into(db.flashcards).insert(
            FlashcardsCompanion.insert(
              frontText: 'Dva',
              backText: 'Two',
              explanation: 'Číslovka 2.',
              nextReviewAt: now.subtract(const Duration(hours: 1)),
              createdAt: now.subtract(const Duration(days: 1)),
            ),
          );

      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      // First card: "Nevím" and rate "Znovu"
      await giveUp(tester);
      await tester.tap(find.text('Znovu'));
      await tester.pumpAndSettle();

      // Second card: answer and rate "Dobré"
      await typeAnswer(tester, 'Two');
      await tester.tap(find.text('Dobré'));
      await tester.pumpAndSettle();

      // Re-queued first card: answer and rate "Dobré" to finish session
      await typeAnswer(tester, 'One');
      await tester.tap(find.text('Dobré'));
      await tester.pumpAndSettle();

      // Session completed state should show both badges without RenderFlex overflow
      expect(find.text('Skvělá práce! Relace dokončena'), findsOneWidget);
      expect(find.text('2 zvládnuto'), findsOneWidget);
      expect(find.text('1 zopakováno'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await drainTimers(tester);
    });

    testWidgets('shows delete confirmation dialog and deletes card from database',
        (WidgetTester tester) async {
      configureViewport(tester);
      final now = DateTime.now();
      final cardId = await db.into(db.flashcards).insert(
            FlashcardsCompanion.insert(
              frontText: 'K smazání',
              backText: 'To be deleted',
              explanation: 'Test mazání.',
              nextReviewAt: now.subtract(const Duration(hours: 1)),
              createdAt: now.subtract(const Duration(days: 1)),
            ),
          );

      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      // Flip card to reveal delete button
      await giveUp(tester);

      final deleteButton = find.byTooltip('Smazat tuto kartičku');
      expect(deleteButton, findsOneWidget);

      await tester.tap(deleteButton);
      await tester.pumpAndSettle();

      // Verify dialog is shown
      expect(find.text('Smazat kartičku?'), findsOneWidget);

      // Confirm delete
      final confirmDelete = find.widgetWithText(FilledButton, 'Smazat');
      await tester.tap(confirmDelete);
      await tester.pumpAndSettle();

      // Verify card was deleted from database
      final remainingCards = await db.select(db.flashcards).get();
      expect(remainingCards.any((c) => c.id == cardId), isFalse);

      await drainTimers(tester);
    });

    testWidgets('card cannot be flipped without an answer attempt',
        (WidgetTester tester) async {
      configureViewport(tester);
      final now = DateTime.now();
      await db.into(db.flashcards).insert(
            FlashcardsCompanion.insert(
              frontText: 'Mám hlad.',
              backText: 'I am hungry.',
              explanation: 'Sloveso to be.',
              nextReviewAt: now.subtract(const Duration(hours: 1)),
              createdAt: now.subtract(const Duration(days: 1)),
            ),
          );

      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      // Klepnutí na kartičku bez odpovědi ji neotočí a ukáže nápovědu
      await tester.tap(find.text('Mám hlad.'));
      await tester.pumpAndSettle();

      expect(find.text('Správné řešení'), findsNothing);
      expect(find.text('Znovu'), findsNothing);
      expect(find.text('Nejdřív odpověz hlasem, napiš, nebo klepni na Nevím'), findsOneWidget);

      // Když je pole prázdné, je v liště mikrofon a potvrzení klávesnicí kartičku neotočí
      expect(find.byTooltip('Odpovědět hlasem'), findsOneWidget);
      expect(find.byTooltip('Odeslat odpověď'), findsNothing);
      await tester.tap(find.byType(TextField));
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pumpAndSettle();
      expect(find.text('Správné řešení'), findsNothing);

      await drainTimers(tester);
    });

    testWidgets('"Nevím" reveals the solution but allows only "Znovu"',
        (WidgetTester tester) async {
      configureViewport(tester);
      final now = DateTime.now();
      final cardId = await db.into(db.flashcards).insert(
            FlashcardsCompanion.insert(
              frontText: 'Uniknout',
              backText: 'escape',
              explanation: 'Sloveso.',
              nextReviewAt: now.subtract(const Duration(hours: 1)),
              createdAt: now.subtract(const Duration(days: 1)),
            ),
          );

      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      await giveUp(tester);
      expect(find.text('Správné řešení'), findsOneWidget);

      // „Snadné“ je zakázané, kartička zůstane neohodnocená
      await tester.tap(find.text('Snadné'));
      await tester.pumpAndSettle();
      expect(find.text('Správné řešení'), findsOneWidget);
      final unchanged = await (db.select(db.flashcards)..where((c) => c.id.equals(cardId))).getSingle();
      expect(unchanged.repetitionCount, 0);

      // „Znovu“ funguje a kartička se vrátí na konec relace
      await tester.tap(find.text('Znovu'));
      await tester.pumpAndSettle();
      expect(find.text('Kartička 2 z 2'), findsOneWidget);
      expect(find.text('Uniknout'), findsOneWidget);

      await drainTimers(tester);
    });

    testWidgets('opens all flashcards browser sheet and filters cards by query',
        (WidgetTester tester) async {
      configureViewport(tester);
      final now = DateTime.now();
      await db.into(db.flashcards).insert(
            FlashcardsCompanion.insert(
              frontText: 'jablko',
              backText: 'apple',
              explanation: '',
              nextReviewAt: now.subtract(const Duration(hours: 1)),
              createdAt: now,
            ),
          );
      await db.into(db.flashcards).insert(
            FlashcardsCompanion.insert(
              frontText: 'letadlo',
              backText: 'airplane',
              explanation: '',
              nextReviewAt: now.add(const Duration(days: 3)),
              createdAt: now,
            ),
          );

      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Všechny kartičky'));
      await tester.pumpAndSettle();

      expect(find.text('Všechny kartičky (2)'), findsOneWidget);
      expect(find.text('apple'), findsOneWidget);
      expect(find.text('airplane'), findsOneWidget);

      // Filtrujeme jen „let“ -> zůstane jen airplane
      await tester.enterText(find.byType(TextField).last, 'let');
      await tester.pumpAndSettle();
      expect(find.text('airplane'), findsOneWidget);
      expect(find.text('apple'), findsNothing);

      await drainTimers(tester);
    });
  });
}
