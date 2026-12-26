import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:aj_tudor/features/chat/chat_bubble.dart';
import 'package:aj_tudor/features/chat/interactive_tutor_text.dart';
import 'package:aj_tudor/core/app_theme.dart';
import 'package:aj_tudor/data/models/chat_message.dart';
import 'package:aj_tudor/services/gemini/gemini_tts_service.dart';

class MockGeminiTtsService extends Mock implements GeminiTtsService {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MockGeminiTtsService mockTts;

  setUp(() {
    mockTts = MockGeminiTtsService();
    when(() => mockTts.speak(any())).thenAnswer((_) async => true);
  });

  Widget buildTestWidget({required String text, required bool isUser, Animation<double>? cursor}) {
    return ProviderScope(
      overrides: [geminiTtsServiceProvider.overrideWithValue(mockTts)],
      child: MaterialApp(
        theme: AppTheme.darkTheme,
        home: Scaffold(
          body: Column(children: [ChatBubble(message: ChatMessage(text, isUser: isUser), cursor: cursor)]),
        ),
      ),
    );
  }

  group('ChatBubble Tests', () {
    testWidgets('the student and the tutor have the same text, only on the other side', (tester) async {
      Future<(TextStyle?, Size, Rect)> look({required bool isUser}) async {
        await tester.pumpWidget(buildTestWidget(text: 'Hello again! Jak se máš?', isUser: isUser));
        final word = tester.widget<Text>(find.text('again!'));
        return (word.style, tester.getSize(find.byType(InteractiveTutorText)), tester.getRect(find.byType(InteractiveTutorText)));
      }

      final student = await look(isUser: true);
      final tutor = await look(isUser: false);

      expect(student.$1, tutor.$1);
      expect(student.$2, tutor.$2);
      final screen = tester.getSize(find.byType(Scaffold)).width;
      expect(tutor.$3.left, screen - student.$3.right);
    });

    testWidgets('tutor message can be played aloud, user message cannot', (WidgetTester tester) async {
      await tester.pumpWidget(buildTestWidget(text: 'Great job! Keep it up.', isUser: false));

      await tester.tap(find.byTooltip('Přehrát zprávu'));
      await tester.pump();
      verify(() => mockTts.speak('Great job! Keep it up.')).called(1);

      await tester.pumpWidget(buildTestWidget(text: 'Thanks!', isUser: true));
      expect(find.byTooltip('Přehrát zprávu'), findsNothing);
    });

    testWidgets('a finished message stays where it grew, the tutor one gets its play button', (tester) async {
      const text = 'So what did you do in Brno last weekend? ' 'It must have been fun to see your friends again after so long.';
      for (final isUser in [false, true]) {
        await tester.pumpWidget(buildTestWidget(text: text, isUser: isUser, cursor: kAlwaysCompleteAnimation));
        final growing = tester.getRect(find.text('long.'));
        if (!isUser) {
          await tester.tap(find.byTooltip('Přehrát zprávu'), warnIfMissed: false);
          verifyNever(() => mockTts.speak(any()));
        }

        await tester.pumpWidget(buildTestWidget(text: text, isUser: isUser));
        await tester.pumpAndSettle();
        expect(tester.getRect(find.text('long.')), growing);
      }
    });

    testWidgets('new words widen the student bubble smoothly', (tester) async {
      await tester.pumpWidget(buildTestWidget(text: 'I like', isUser: true, cursor: kAlwaysCompleteAnimation));
      final before = tester.getRect(find.text('I')).left;

      await tester.pumpWidget(buildTestWidget(text: 'I like playing', isUser: true, cursor: kAlwaysCompleteAnimation));
      await tester.pump(const Duration(milliseconds: 60));
      final during = tester.getRect(find.text('I')).left;
      await tester.pump(const Duration(milliseconds: 200));
      final after = tester.getRect(find.text('I')).left;

      expect(during, lessThan(before));
      expect(after, lessThan(during));
    });

    testWidgets('long press on the student message copies it, on an English word it selects the word',
        (WidgetTester tester) async {
      String? clipboardData;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (MethodCall methodCall) async {
        if (methodCall.method == 'Clipboard.setData') {
          clipboardData = (methodCall.arguments as Map)['text'];
          return null;
        }
        return null;
      });

      await tester.pumpWidget(
        buildTestWidget(text: 'I visited my friends. Jak se řekne tchyně?', isUser: true),
      );

      final onWord = await tester.startGesture(tester.getCenter(find.text('friends.')));
      await tester.pump(const Duration(seconds: 1));
      expect(clipboardData, isNull);
      await onWord.cancel();
      await tester.pumpAndSettle();

      await tester.longPress(find.text('tchyně?'));
      await tester.pumpAndSettle();

      expect(clipboardData, 'I visited my friends. Jak se řekne tchyně?');
      expect(find.text('Zpráva zkopírována do schránky'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
    });

    testWidgets('long message takes at most 85 % of the screen width', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(buildTestWidget(text: 'long message ' * 40, isUser: true));

      final bubble = find.descendant(of: find.byType(ChatBubble), matching: find.byType(Container)).first;
      // Bublina obejme nejdelší řádek, do plné šířky mu může chybět nejvýš jedno slovo
      expect(tester.getSize(bubble).width, inInclusiveRange(600, 680));
    });
  });
}
