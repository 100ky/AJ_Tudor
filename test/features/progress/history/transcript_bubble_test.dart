import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:aj_tudor/core/app_theme.dart';
import 'package:aj_tudor/data/database/app_database.dart';
import 'package:aj_tudor/features/chat/interactive_tutor_text.dart';
import 'package:aj_tudor/features/progress/history/transcript_bubble.dart';

void main() {
  late int reports;

  setUp(() => reports = 0);

  Future<void> show(WidgetTester tester, {required String speaker, bool inFlashcard = false}) => tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: Scaffold(
              body: TranscriptBubble(
                transcript: Transcript(
                  id: 1,
                  sessionId: 1,
                  speaker: speaker,
                  content: 'I visited my friends. A jak se řekne tchyně?',
                  timestamp: DateTime(2026, 12, 26),
                  inFlashcard: inFlashcard,
                ),
                error: null,
                onAddToFlashcards: () {},
                onReportIssue: () => reports++,
              ),
            ),
          ),
        ),
      );

  testWidgets('both speakers have the same text and the student one is known as such', (tester) async {
    await show(tester, speaker: 'tutor');
    final tutor = tester.widget<Text>(find.text('friends.')).style;
    expect(tester.widget<InteractiveTutorText>(find.byType(InteractiveTutorText)).byStudent, isFalse);
    expect(find.byTooltip('Přehrát zprávu'), findsOneWidget);

    await show(tester, speaker: 'user', inFlashcard: true);
    expect(tester.widget<Text>(find.text('friends.')).style, tutor);
    expect(tester.widget<InteractiveTutorText>(find.byType(InteractiveTutorText)).byStudent, isTrue);
    expect(find.byTooltip('Přehrát zprávu'), findsNothing);
    expect(find.text('V kartičkách'), findsOneWidget);

    // Ikony pod textem začínají na stejné svislici jako text
    final text = tester.getRect(find.text('I')).left;
    expect(tester.getRect(find.byIcon(Icons.flag_outlined)).left, closeTo(text, 3));
  });

  testWidgets('an issue can be reported with the flag or by holding the bubble outside English words', (tester) async {
    for (final speaker in ['tutor', 'user']) {
      reports = 0;
      await show(tester, speaker: speaker);

      await tester.tap(find.byTooltip('Nahlásit problém'));
      expect(reports, 1);
      await tester.longPress(find.text('tchyně?'));
      expect(reports, 2);

      // Podržené anglické slovo se označuje k překladu
      final onWord = await tester.startGesture(tester.getCenter(find.text('friends.')));
      await tester.pump(const Duration(seconds: 1));
      await onWord.cancel();
      await tester.pumpAndSettle();
      expect(reports, 2);
    }
  });
}
