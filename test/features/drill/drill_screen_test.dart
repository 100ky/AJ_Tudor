import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:aj_tudor/features/drill/drill_screen.dart';
import 'package:aj_tudor/features/drill/grammar_drill_controller.dart';
import 'package:aj_tudor/core/app_theme.dart';
import 'package:aj_tudor/features/chat/chat_bubble.dart';
import 'package:aj_tudor/features/chat/interactive_tutor_text.dart';
import 'package:aj_tudor/data/database/app_database.dart';
import 'package:aj_tudor/data/repositories/drill_repository.dart';
import 'package:aj_tudor/core/config_providers.dart';
import 'package:aj_tudor/data/data_providers.dart';
import 'package:aj_tudor/services/gemini/gemini_providers.dart';
import 'package:aj_tudor/services/gemini/gemini_batch_client.dart';
import 'package:aj_tudor/services/gemini/gemini_tts_service.dart';

class MockGeminiBatchClient extends Mock implements GeminiBatchClient {}
class MockDrillRepository extends Mock implements DrillRepository {}
class MockGeminiTtsService extends Mock implements GeminiTtsService {}

/// Odpověď modelu v drilu: text, výsledky vět podle čísel a nové věty.
String _reply(String text, {Map<int, bool> results = const {}, List<String> sentences = const []}) => jsonEncode({
      'reply': text,
      'results': [
        for (final MapEntry(:key, :value) in results.entries)
          {'sentence': key, 'student': 'English', 'mistake': '', 'verdict': value ? 'right' : 'wrong'},
      ],
      'newSentences': [for (final czech in sentences) {'english': 'English: $czech', 'czech': czech}],
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MockGeminiBatchClient mockBatchClient;
  late MockDrillRepository mockRepo;
  late MockGeminiTtsService mockTts;
  late SharedPreferences prefs;

  setUp(() async {
    mockBatchClient = MockGeminiBatchClient();
    mockRepo = MockDrillRepository();
    mockTts = MockGeminiTtsService();
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();

    when(() => mockTts.speak(any())).thenAnswer((_) async => true);
    when(() => mockRepo.getDue(limit: any(named: 'limit'), focus: any(named: 'focus'))).thenAnswer((_) async => []);
    when(() => mockRepo.getRecent(limit: any(named: 'limit'))).thenAnswer((_) async => []);
    when(() => mockRepo.saveResult(
        czech: any(named: 'czech'), focus: any(named: 'focus'), correct: any(named: 'correct'))).thenAnswer((_) async {});
  });

  /// Tutor na další zprávu odpoví podle [answer].
  void answerWith(Future<String> Function() answer) {
    when(() => mockBatchClient.sendMessage(
          any(),
          history: any(named: 'history'),
          systemPrompt: any(named: 'systemPrompt'),
          responseSchema: any(named: 'responseSchema'),
        )).thenAnswer((_) => answer());
  }

  Future<void> sendText(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pumpAndSettle();
  }

  Widget buildTestWidget({
    bool hasClient = true,
    DrillFocus? focus,
    List<DrilledSentence> due = const [],
  }) {
    return ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        geminiDrillClientProvider.overrideWithValue(hasClient ? mockBatchClient : null),
        drillRepositoryProvider.overrideWithValue(mockRepo),
        drillFocusProvider.overrideWithValue(focus),
        dueDrillSentencesProvider.overrideWith((ref) => Stream.value(due)),
        geminiTtsServiceProvider.overrideWithValue(mockTts),
        userProfileProvider.overrideWith((ref) => Stream.value(null)),
      ],
      child: MaterialApp(
        theme: AppTheme.darkTheme,
        home: const DrillScreen(),
      ),
    );
  }

  group('DrillScreen (Dril) Tests', () {
    testWidgets('renders empty state with drill starter card and input field', (WidgetTester tester) async {
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      expect(find.byType(DrillScreen), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
      expect(find.text('Gramatická cvičebna'), findsOneWidget);
      expect(find.text('Spustit gramatický dril'), findsOneWidget);
      expect(find.text('Běžná gramatika'), findsOneWidget);
      expect(find.textContaining('Zatím nemáš nasbírané chyby'), findsOneWidget);
    });

    testWidgets('shows what the drill practises, examples from the calls and what comes back', (tester) async {
      ErrorLog error(int id) => ErrorLog(
            id: id,
            sessionId: 1,
            errorType: 'grammar',
            category: 'preposition',
            userSaid: 'špatně $id',
            correctForm: 'dobře $id',
            explanation: '',
            timestamp: DateTime(2026, 12, 26),
            inFlashcard: false,
          );
      final due = [
        for (final czech in ['Včera pršelo.', 'Přišla pozdě.'])
          DrilledSentence(
            czech: czech,
            focus: 'tense',
            practisedAt: DateTime(2026, 12, 26),
            nextReviewAt: DateTime(2026, 12, 28),
          ),
      ];
      await tester.pumpWidget(buildTestWidget(
        focus: DrillFocus('preposition', errors: [for (var id = 1; id <= 4; id++) error(id)]),
        due: due,
      ));
      await tester.pumpAndSettle();

      expect(find.text('Předložky'), findsOneWidget);
      expect(find.text('Tvoje nejčastější chyba z posledních hovorů'), findsOneWidget);
      expect(find.text('špatně 3'), findsOneWidget);
      expect(find.text('dobře 3'), findsOneWidget);
      expect(find.text('špatně 4'), findsNothing);
      expect(find.text('Z minula se ti vrací 2 věty.'), findsOneWidget);
    });

    testWidgets('shows warning SnackBar when starting drill without API client', (WidgetTester tester) async {
      await tester.pumpWidget(buildTestWidget(hasClient: false));
      await tester.pumpAndSettle();

      // Tap on Spustit gramatický dril button
      await tester.tap(find.text('Spustit gramatický dril'));
      await tester.pumpAndSettle();

      expect(find.text('Chybí API klíč! Nastavte ho v Settings.'), findsOneWidget);
    });

    testWidgets('starts drill and displays AI explanation and sentences to translate',
        (WidgetTester tester) async {
      final completer = Completer<String>();
      answerWith(() => completer.future);

      await tester.pumpWidget(buildTestWidget(hasClient: true));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Spustit gramatický dril'));
      await tester.pump();

      // Loading indicator in chat list is displayed
      expect(find.text('Tutor vyhodnocuje a připravuje cvičení...'), findsOneWidget);

      completer.complete(_reply('Vysvětlení: Minulý čas prostý vyjadřuje ukončený děj v minulosti.', sentences: ['Včera jsem šel do kina.']));
      await tester.pumpAndSettle();

      // Zadání studenta i odpověď tutora mají stejný text s překladem
      expect(find.byType(InteractiveTutorText), findsNWidgets(2));
      expect(find.text('Vysvětlení:'), findsOneWidget);
      expect(find.text('kina.'), findsOneWidget);
      expect(find.byType(ChatBubble), findsNWidgets(2)); // User kickoff + Tutor response
    });

    testWidgets('sends user translation via text field and receives evaluation',
        (WidgetTester tester) async {
      answerWith(() async => _reply('Výborně! Yesterday I went to the cinema je správně!'));

      await tester.pumpWidget(buildTestWidget(hasClient: true));
      await tester.pumpAndSettle();

      // Enter text into input
      await tester.enterText(find.byType(TextField), 'Yesterday I went to the cinema');
      await tester.pump();

      // Tap send button
      final sendButton = find.byIcon(Icons.arrow_upward_rounded);
      expect(sendButton, findsOneWidget);

      await tester.tap(sendButton);
      await tester.pump();

      // User message is now in the list
      expect(
        find.byWidgetPredicate((w) => w is ChatBubble && w.message.text == 'Yesterday I went to the cinema'),
        findsOneWidget,
      );

      await tester.pumpAndSettle();

      // AI evaluation is displayed with words parsed by InteractiveTutorText
      expect(find.byType(InteractiveTutorText), findsNWidgets(2));
      expect(find.text('Výborně!'), findsOneWidget);
      expect(find.text('správně!'), findsOneWidget);
    });

    testWidgets('after the last sentence it shows the score and offers more sentences', (tester) async {
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();
      answerWith(() async => _reply('Pravidlo.', sentences: ['Včera pršelo.', 'Přišla pozdě.']));
      await tester.tap(find.text('Spustit gramatický dril'));
      await tester.pumpAndSettle();
      expect(find.text('Další věty'), findsNothing);

      answerWith(() async => _reply('Skoro.', results: {1: false}));
      await sendText(tester, 'It rains yesterday.');
      expect(find.text('Další věty'), findsNothing);

      answerWith(() async => _reply('Správně!', results: {2: true}));
      await sendText(tester, 'She came late.');
      expect(find.text('Správně 1, špatně 1. Nezvládnutá věta se ti vrátí za 2\u00A0dny.'), findsOneWidget);

      answerWith(() async => _reply('Jdeme dál.', sentences: ['Mám hlad.']));
      await tester.tap(find.text('Další věty'));
      await tester.pumpAndSettle();
      expect(find.byWidgetPredicate((w) => w is ChatBubble && w.message.text.endsWith('\n3. Mám hlad.')), findsOneWidget);
      expect(find.textContaining('Nezvládnutá věta'), findsNothing);
    });

    testWidgets('a start that failed can be tried again', (tester) async {
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();
      answerWith(() async => throw Exception('přetížené'));
      await tester.tap(find.text('Spustit gramatický dril'));
      await tester.pumpAndSettle();
      expect(find.byWidgetPredicate((w) => w is ChatBubble && w.message.text.contains('přetížené')), findsOneWidget);

      answerWith(() async => _reply('Pravidlo.', sentences: ['Včera pršelo.']));
      await tester.tap(find.text('Zkusit znovu'));
      await tester.pumpAndSettle();
      expect(find.byWidgetPredicate((w) => w is ChatBubble && w.message.text.endsWith('1. Včera pršelo.')), findsOneWidget);
      expect(find.byWidgetPredicate((w) => w is ChatBubble && w.message.text.contains('přetížené')), findsNothing);
      expect(find.text('Zkusit znovu'), findsNothing);
    });

    testWidgets('a text written while the tutor answers stays in the field', (tester) async {
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();
      final completer = Completer<String>();
      answerWith(() => completer.future);
      await tester.tap(find.text('Spustit gramatický dril'));
      await tester.pump();

      await tester.enterText(find.byType(TextField), 'It rained.');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(find.widgetWithText(TextField, 'It rained.'), findsOneWidget);

      completer.complete(_reply('Pravidlo.', sentences: ['Pršelo.']));
      await tester.pumpAndSettle();
    });
  });
}
