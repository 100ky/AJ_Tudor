import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:aj_tudor/features/conversation/widgets/chat_bubble.dart';
import 'package:aj_tudor/features/conversation/widgets/interactive_tutor_text.dart';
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

  Widget buildTestWidget({required String text, required bool isUser}) {
    return ProviderScope(
      overrides: [geminiTtsServiceProvider.overrideWithValue(mockTts)],
      child: MaterialApp(
        theme: AppTheme.darkTheme,
        home: Scaffold(body: ChatBubble(message: ChatMessage(text, isUser: isUser))),
      ),
    );
  }

  group('ChatBubble Tests', () {
    testWidgets('renders user message on right as plain text',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        buildTestWidget(text: 'Hello, tutor!', isUser: true),
      );

      // Verify text
      expect(find.text('Hello, tutor!'), findsOneWidget);

      // Verify alignment
      final align = tester.widget<Align>(find.byType(Align).first);
      expect(align.alignment, Alignment.centerRight);

      // Verify user bubble uses plain Text, not InteractiveTutorText
      expect(find.byType(InteractiveTutorText), findsNothing);
    });

    testWidgets('renders tutor message on left with InteractiveTutorText',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        buildTestWidget(text: 'Hello! **How** are you doing today?', isUser: false),
      );

      // Verify InteractiveTutorText is used for tutor messages
      expect(find.byType(InteractiveTutorText), findsOneWidget);

      // Verify alignment
      final align = tester.widget<Align>(find.byType(Align).first);
      expect(align.alignment, Alignment.centerLeft);
    });

    testWidgets('tutor message can be played aloud, user message cannot', (WidgetTester tester) async {
      await tester.pumpWidget(buildTestWidget(text: 'Great job! Keep it up.', isUser: false));

      await tester.tap(find.byTooltip('Přehrát zprávu'));
      await tester.pump();
      verify(() => mockTts.speak('Great job! Keep it up.')).called(1);

      await tester.pumpWidget(buildTestWidget(text: 'Thanks!', isUser: true));
      expect(find.byTooltip('Přehrát zprávu'), findsNothing);
    });

    testWidgets('long press on user message copies text and shows SnackBar',
        (WidgetTester tester) async {
      // Mock clipboard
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
        buildTestWidget(text: 'Copy this message', isUser: true),
      );

      // Long press
      await tester.longPress(find.text('Copy this message'));
      await tester.pumpAndSettle();

      expect(clipboardData, 'Copy this message');
      expect(find.text('Zpráva zkopírována do schránky'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
    });

    testWidgets('long message takes at most 85 % of the screen width', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(buildTestWidget(text: 'long message ' * 40, isUser: true));

      final bubble = find.descendant(of: find.byType(ChatBubble), matching: find.byType(Container)).first;
      expect(tester.getSize(bubble).width, 680);
    });
  });
}
