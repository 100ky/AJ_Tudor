import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:aj_tudor/features/chat/interactive_tutor_text.dart';
import 'package:aj_tudor/features/chat/word_translation_sheet.dart';
import 'package:aj_tudor/core/app_theme.dart';
import 'package:aj_tudor/core/failure.dart';
import 'package:aj_tudor/core/utils/result.dart';
import 'package:aj_tudor/services/agents/voice_tutor_agent.dart';
import 'package:aj_tudor/services/gemini/translation_service.dart';
import 'package:aj_tudor/services/gemini/gemini_tts_service.dart';

class MockWordTranslationService extends Mock implements WordTranslationService {}
class MockGeminiTtsService extends Mock implements GeminiTtsService {}

class TestVoiceTutorAgent extends VoiceTutorAgent {
  final TutorState initialStatus;

  /// Pauzy a obnovení hovoru v pořadí, v jakém o ně okno požádalo.
  final List<String> calls = [];

  TestVoiceTutorAgent({this.initialStatus = TutorState.idle});

  @override
  VoiceTutorState build() => VoiceTutorState(status: initialStatus);

  @override
  Future<void> pauseSession() async {
    calls.add('pause');
    state = VoiceTutorState(status: TutorState.paused);
  }

  @override
  Future<void> resumeSession() async {
    calls.add('resume');
    state = VoiceTutorState(status: TutorState.listening);
  }

  void endCall() => state = VoiceTutorState(status: TutorState.idle);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MockWordTranslationService mockTranslationService;
  late MockGeminiTtsService mockTtsService;
  late TestVoiceTutorAgent testVoiceAgent;

  setUp(() {
    mockTranslationService = MockWordTranslationService();
    mockTtsService = MockGeminiTtsService();
    testVoiceAgent = TestVoiceTutorAgent(initialStatus: TutorState.idle);

    when(() => mockTtsService.speak(any())).thenAnswer((_) async => true);
    when(() => mockTranslationService.saveToFlashcards(
          englishText: any(named: 'englishText'),
          czechText: any(named: 'czechText'),
          contextSentence: any(named: 'contextSentence'),
        )).thenAnswer((_) async => const Result.success((id: 42, isNew: true)));
    when(() => mockTranslationService.removeFromFlashcards(any()))
        .thenAnswer((_) async => const Result.success(null));
  });

  Widget buildTestWidget({
    required Widget child,
    ThemeMode themeMode = ThemeMode.light,
  }) {
    return ProviderScope(
      overrides: [
        wordTranslationServiceProvider.overrideWithValue(mockTranslationService),
        geminiTtsServiceProvider.overrideWithValue(mockTtsService),
        voiceTutorAgentProvider.overrideWith(() => testVoiceAgent),
      ],
      child: MaterialApp(
        theme: AppTheme.darkTheme,
        themeMode: themeMode,
        home: Scaffold(
          body: child,
        ),
      ),
    );
  }

  group('WordTranslationSheet Tests', () {
    testWidgets('shows loading state, displays translation and saves to flashcards only on tap',
        (WidgetTester tester) async {
      final completer = Completer<Result<String>>();
      when(() => mockTranslationService.translate(
            text: any(named: 'text'),
            contextSentence: any(named: 'contextSentence'),
          )).thenAnswer((_) => completer.future);

      await tester.pumpWidget(
        buildTestWidget(
          child: const WordTranslationSheet(
            englishText: 'apple',
            contextSentence: 'I eat an apple every day.',
          ),
        ),
      );

      // Loading indicator present initially
      expect(find.text('Překládám v kontextu věty...'), findsOneWidget);

      // Complete the translation
      completer.complete(const Result.success('jablko'));
      await tester.pumpAndSettle();

      // Verify translation is displayed, nothing saved yet
      expect(find.text('apple'), findsOneWidget);
      expect(find.text('jablko'), findsOneWidget);
      expect(find.text('Není v kartičkách'), findsOneWidget);
      verifyNever(() => mockTranslationService.saveToFlashcards(
            englishText: any(named: 'englishText'),
            czechText: any(named: 'czechText'),
            contextSentence: any(named: 'contextSentence'),
          ));

      await tester.tap(find.text('+ Uložit'));
      await tester.pumpAndSettle();

      expect(find.text('Uloženo do Smart Flashcards! 🃏'), findsOneWidget);
      verify(() => mockTranslationService.saveToFlashcards(
            englishText: 'apple',
            czechText: 'jablko',
            contextSentence: 'I eat an apple every day.',
          )).called(1);
    });

    testWidgets('displays error message when translation fails', (WidgetTester tester) async {
      when(() => mockTranslationService.translate(
            text: any(named: 'text'),
            contextSentence: any(named: 'contextSentence'),
          )).thenAnswer((_) async => const Result.failure(GeminiFailure('Telefon je bez internetu.')));

      await tester.pumpWidget(
        buildTestWidget(
          child: const WordTranslationSheet(
            englishText: 'unknown_word',
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('Překlad se nepodařilo načíst. Telefon je bez internetu.'), findsOneWidget);
      expect(find.text('+ Uložit'), findsNothing);

      // Zkusit znovu
      when(() => mockTranslationService.translate(
            text: any(named: 'text'),
            contextSentence: any(named: 'contextSentence'),
          )).thenAnswer((_) async => const Result.success('neznámé slovo'));
      await tester.tap(find.text('Zkusit znovu'));
      await tester.pumpAndSettle();
      expect(find.text('neznámé slovo'), findsOneWidget);
    });

    testWidgets('plays pronunciation when audio icon is tapped', (WidgetTester tester) async {
      when(() => mockTranslationService.translate(
            text: any(named: 'text'),
            contextSentence: any(named: 'contextSentence'),
          )).thenAnswer((_) async => const Result.success('ahoj'));

      await tester.pumpWidget(
        buildTestWidget(
          child: const WordTranslationSheet(
            englishText: 'hello',
          ),
        ),
      );

      await tester.pumpAndSettle();

      final ttsButton = find.byIcon(Icons.volume_up_rounded);
      expect(ttsButton, findsOneWidget);

      await tester.tap(ttsButton);
      await tester.pump();

      verify(() => mockTtsService.speak('hello')).called(1);
    });

    testWidgets('allows expanding phrase with left and right buttons', (WidgetTester tester) async {
      when(() => mockTranslationService.translate(
            text: any(named: 'text'),
            contextSentence: any(named: 'contextSentence'),
          )).thenAnswer((_) async => const Result.success('rychlý běh'));

      await tester.pumpWidget(
        buildTestWidget(
          child: const WordTranslationSheet(
            englishText: 'fast',
            contextSentence: 'the quick fast brown fox',
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('+ Slovo vlevo'), findsOneWidget);
      expect(find.text('+ Slovo vpravo'), findsOneWidget);

      // Tap + Slovo vpravo
      await tester.tap(find.text('+ Slovo vpravo'));
      await tester.pumpAndSettle();

      // Now english text should include "fast brown"
      expect(find.text('fast brown'), findsOneWidget);
    });

    testWidgets('toggles flashcard from saved to unsaved (Vrátit)', (WidgetTester tester) async {
      when(() => mockTranslationService.translate(
            text: any(named: 'text'),
            contextSentence: any(named: 'contextSentence'),
          )).thenAnswer((_) async => const Result.success('kočka'));

      await tester.pumpWidget(
        buildTestWidget(
          child: const WordTranslationSheet(
            englishText: 'cat',
          ),
        ),
      );

      await tester.pumpAndSettle();

      await tester.tap(find.text('+ Uložit'));
      await tester.pumpAndSettle();
      expect(find.text('Vrátit ↩'), findsOneWidget);

      // Tap Vrátit ↩
      await tester.tap(find.text('Vrátit ↩'));
      await tester.pumpAndSettle();

      verify(() => mockTranslationService.removeFromFlashcards(42)).called(1);
      expect(find.text('Není v kartičkách'), findsOneWidget);
      expect(find.text('+ Uložit'), findsOneWidget);
    });

    testWidgets('a card that existed before has no undo', (WidgetTester tester) async {
      when(() => mockTranslationService.translate(
            text: any(named: 'text'),
            contextSentence: any(named: 'contextSentence'),
          )).thenAnswer((_) async => const Result.success('kočka'));
      when(() => mockTranslationService.saveToFlashcards(
            englishText: any(named: 'englishText'),
            czechText: any(named: 'czechText'),
            contextSentence: any(named: 'contextSentence'),
          )).thenAnswer((_) async => const Result.success((id: 7, isNew: false)));

      await tester.pumpWidget(
        buildTestWidget(child: const WordTranslationSheet(englishText: 'cat')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('+ Uložit'));
      await tester.pumpAndSettle();

      expect(find.text('Tuhle kartičku už máš'), findsOneWidget);
      expect(find.text('Vrátit ↩'), findsNothing);
      expect(find.text('+ Uložit'), findsNothing);
    });

    testWidgets('shows the sentence without formatting, but not when it is all selected', (WidgetTester tester) async {
      when(() => mockTranslationService.translate(
            text: any(named: 'text'),
            contextSentence: any(named: 'contextSentence'),
          )).thenAnswer((_) async => const Result.success('překlad'));

      await tester.pumpWidget(
        buildTestWidget(
          child: const WordTranslationSheet(englishText: 'sleep', contextSentence: 'Cats **sleep** a lot.'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('„Cats sleep a lot.“'), findsOneWidget);

      await tester.pumpWidget(
        buildTestWidget(
          child: const WordTranslationSheet(
            key: ValueKey('whole'),
            englishText: 'Cats sleep a lot',
            contextSentence: 'Cats **sleep** a lot.',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('„'), findsNothing);
    });

    testWidgets('pops the navigator when close button is tapped', (WidgetTester tester) async {
      when(() => mockTranslationService.translate(
            text: any(named: 'text'),
            contextSentence: any(named: 'contextSentence'),
          )).thenAnswer((_) async => const Result.success('pes'));

      bool popped = false;

      await tester.pumpWidget(
        buildTestWidget(
          child: Navigator(
            onDidRemovePage: (page) {
              popped = true;
            },
            pages: [
              MaterialPage(
                child: Scaffold(
                  body: WordTranslationSheet(
                    englishText: 'dog',
                  ),
                ),
              ),
            ],
          ),
        ),
      );

      await tester.pumpAndSettle();

      final closeButton = find.byIcon(Icons.close_rounded);
      expect(closeButton, findsOneWidget);

      await tester.tap(closeButton);
      await tester.pumpAndSettle();

      expect(popped, isTrue);
    });

    testWidgets('when selecting full sentence, does NOT auto-save sentence and displays word chips',
        (WidgetTester tester) async {
      when(() => mockTranslationService.translate(
            text: 'Running clears my head',
            contextSentence: any(named: 'contextSentence'),
          )).thenAnswer((_) async => const Result.success('Běhání mi čistí hlavu'));

      when(() => mockTranslationService.translate(
            text: 'head',
            contextSentence: any(named: 'contextSentence'),
          )).thenAnswer((_) async => const Result.success('hlava'));

      await tester.pumpWidget(
        buildTestWidget(
          child: const WordTranslationSheet(
            englishText: 'Running clears my head',
          ),
        ),
      );

      await tester.pumpAndSettle();

      // 1. Translated sentence is displayed
      expect(find.text('Běhání mi čistí hlavu'), findsOneWidget);

      // 2. Whole sentence is NOT auto-saved to flashcards
      verifyNever(() => mockTranslationService.saveToFlashcards(
            englishText: 'Running clears my head',
            czechText: any(named: 'czechText'),
            contextSentence: any(named: 'contextSentence'),
          ));

      expect(find.text('Není v kartičkách (vyber slovo výše)'), findsOneWidget);
      expect(find.text('+ Uložit celou větu'), findsOneWidget);

      // 3. Word chips are displayed
      expect(find.text('Vyber slovíčko z věty pro kartičku:'), findsOneWidget);
      expect(find.text('Running'), findsOneWidget);
      expect(find.text('clears'), findsOneWidget);
      expect(find.text('head'), findsOneWidget);

      // 4. Tap on chip "head" -> switches to word and saves it
      await tester.tap(find.text('head'));
      await tester.pumpAndSettle();

      verify(() => mockTranslationService.saveToFlashcards(
            englishText: 'head',
            czechText: 'hlava',
            contextSentence: 'Running clears my head',
          )).called(1);

      expect(find.text('Uloženo do Smart Flashcards! 🃏'), findsOneWidget);
    });
  });

  group('WordTranslationSheet.show and the call', () {
    /// Stránka s textem tutora; klepnutím na slovo se otevře překlad.
    Future<void> openSheet(WidgetTester tester, {ValueNotifier<bool>? bubbleVisible}) async {
      when(() => mockTranslationService.translate(
            text: any(named: 'text'),
            contextSentence: any(named: 'contextSentence'),
          )).thenAnswer((_) async => const Result.success('překlad'));
      await tester.pumpWidget(
        buildTestWidget(
          child: ValueListenableBuilder(
            valueListenable: bubbleVisible ?? ValueNotifier(true),
            builder: (_, visible, _) => visible
                ? const InteractiveTutorText(text: 'I want to go to school.')
                : const SizedBox.shrink(),
          ),
        ),
      );
      await tester.tap(find.text('school.'));
      await tester.pumpAndSettle();
      expect(find.byType(WordTranslationSheet), findsOneWidget);
    }

    Future<void> closeSheet(WidgetTester tester) async {
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();
      expect(find.byType(WordTranslationSheet), findsNothing);
    }

    testWidgets('pauses a running call and resumes it after closing', (tester) async {
      testVoiceAgent = TestVoiceTutorAgent(initialStatus: TutorState.speaking);

      await openSheet(tester);
      expect(testVoiceAgent.calls, ['pause']);

      await closeSheet(tester);
      expect(testVoiceAgent.calls, ['pause', 'resume']);
    });

    testWidgets('resumes the call even when the tapped message is gone', (tester) async {
      testVoiceAgent = TestVoiceTutorAgent(initialStatus: TutorState.listening);
      final bubbleVisible = ValueNotifier(true);

      await openSheet(tester, bubbleVisible: bubbleVisible);
      bubbleVisible.value = false;
      await tester.pumpAndSettle();

      await closeSheet(tester);
      expect(testVoiceAgent.calls, ['pause', 'resume']);
    });

    testWidgets('leaves alone a call that is paused by the student or ended meanwhile', (tester) async {
      testVoiceAgent = TestVoiceTutorAgent(initialStatus: TutorState.paused);
      await openSheet(tester);
      await closeSheet(tester);
      expect(testVoiceAgent.calls, isEmpty);

      testVoiceAgent = TestVoiceTutorAgent(initialStatus: TutorState.listening);
      await tester.pumpWidget(const SizedBox.shrink());
      await openSheet(tester);
      testVoiceAgent.endCall();
      await closeSheet(tester);
      expect(testVoiceAgent.calls, ['pause']);
    });

    testWidgets("knows when the word comes from the student's own message", (tester) async {
      await openSheet(tester);
      expect(tester.widget<WordTranslationSheet>(find.byType(WordTranslationSheet)).byStudent, isFalse);
      await closeSheet(tester);

      await tester.pumpWidget(
        buildTestWidget(child: const InteractiveTutorText(text: 'I was visit my friends.', byStudent: true)),
      );
      await tester.tap(find.text('visit'));
      await tester.pumpAndSettle();
      expect(tester.widget<WordTranslationSheet>(find.byType(WordTranslationSheet)).byStudent, isTrue);
    });

    testWidgets('expands from the tapped occurrence of a repeated word', (tester) async {
      when(() => mockTranslationService.translate(
            text: any(named: 'text'),
            contextSentence: any(named: 'contextSentence'),
          )).thenAnswer((_) async => const Result.success('překlad'));
      await tester.pumpWidget(
        buildTestWidget(child: const InteractiveTutorText(text: '**I** want to go — to school.')),
      );

      await tester.tap(find.text('to').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('+ Slovo vpravo'));
      await tester.pumpAndSettle();

      expect(
        find.descendant(of: find.byType(WordTranslationSheet), matching: find.text('to school')),
        findsOneWidget,
      );
    });
  });
}
