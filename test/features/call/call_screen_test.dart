import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:aj_tudor/core/app_theme.dart';
import 'package:aj_tudor/features/chat/chat_bubble.dart';
import 'package:aj_tudor/data/database/app_database.dart';
import 'package:aj_tudor/data/models/chat_message.dart';
import 'package:aj_tudor/data/repositories/scenario_repository.dart';
import 'package:aj_tudor/data/repositories/session_repository.dart';
import 'package:aj_tudor/services/agents/voice_tutor/conversation_cards.dart';
import 'package:aj_tudor/features/call/call_screen.dart';
import 'package:aj_tudor/features/call/widgets/fluid_voice_wave.dart';
import 'package:aj_tudor/core/config_providers.dart';
import 'package:aj_tudor/data/data_providers.dart';
import 'package:aj_tudor/services/agents/scenario_planner_agent.dart';
import 'package:aj_tudor/services/agents/topic_preparation_agent.dart';
import 'package:aj_tudor/services/agents/voice_tutor_agent.dart';
import 'package:aj_tudor/services/agents/voice_director_agent.dart';
import 'package:aj_tudor/services/audio/audio_session_controller.dart';


class MockAudioSessionController extends Mock implements AudioSessionController {}
class MockScenarioPlannerAgent extends Mock implements ScenarioPlannerAgent {}

class FakeVoiceTutorAgent extends VoiceTutorAgent {
  final VoiceTutorState initialState;
  bool startSessionCalled = false;
  String? stopSessionReason;
  bool pauseSessionCalled = false;
  bool resumeSessionCalled = false;
  int? selectedId;

  FakeVoiceTutorAgent([VoiceTutorState? state])
      : initialState = state ?? VoiceTutorState();

  @override
  VoiceTutorState build() => initialState;

  @override
  Future<void> startSession({int? scenarioId, String? scenarioContext}) async {
    startSessionCalled = true;
    state = state.copyWith(status: TutorState.listening);
  }

  @override
  Future<void> stopSession([String reason = 'user_ended']) async {
    stopSessionReason = reason;
    state = state.copyWith(status: TutorState.idle);
  }

  @override
  Future<void> pauseSession() async {
    pauseSessionCalled = true;
    state = state.copyWith(status: TutorState.paused);
  }

  @override
  Future<void> resumeSession() async {
    resumeSessionCalled = true;
    state = state.copyWith(status: TutorState.listening);
  }

  @override
  void selectScenario(int? id, String? instruction) {
    selectedId = id;
    state = state.copyWith(selectedScenarioId: id, scenarioContext: instruction, lessonMode: false);
  }
}

class FakeTopicPreparationAgent extends TopicPreparationAgent {
  final TopicPreparationState initialState;
  FakeTopicPreparationAgent([this.initialState = const TopicPreparationState()]);

  @override
  TopicPreparationState build() => initialState;

  @override
  Future<void> selectTopic(TopicKind kind) async {
    state = state.copyWith(selection: TopicSelection(topics: state.topics, preferredKind: kind));
  }
}

class FakeVoiceDirectorAgent extends VoiceDirectorAgent {
  final VoiceDirectorState initialState;
  bool dismissTipCalled = false;
  FakeVoiceDirectorAgent([this.initialState = const VoiceDirectorState()]);

  @override
  VoiceDirectorState build() => initialState;

  @override
  void dismissTip() {
    dismissTipCalled = true;
    state = state.copyWith(clearTip: true);
  }
}


void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late SessionRepository repo;
  late SharedPreferences prefs;
  late MockAudioSessionController mockAudio;
  late MockScenarioPlannerAgent mockPlanner;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repo = SessionRepository(db);
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    mockAudio = MockAudioSessionController();
    mockPlanner = MockScenarioPlannerAgent();

    when(() => mockAudio.captureVolumeStream).thenAnswer((_) => const Stream.empty());
    when(() => mockAudio.playbackVolumeStream).thenAnswer((_) => const Stream.empty());
    when(() => mockPlanner.planScenarios()).thenAnswer((_) async {});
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

  Widget buildTestWidget({
    required FakeVoiceTutorAgent fakeTutorAgent,
    FakeVoiceDirectorAgent? fakeDirectorAgent,
    TopicPreparationState? topicState,
    List<Flashcard>? dueCards,
  }) {
    return ProviderScope(
      overrides: [
        if (dueCards != null) dueFlashcardsProvider.overrideWith((ref) => Stream.value(dueCards)),
        sharedPreferencesProvider.overrideWithValue(prefs),
        databaseProvider.overrideWithValue(db),
        sessionRepositoryProvider.overrideWithValue(repo),
        audioSessionControllerProvider.overrideWithValue(mockAudio),
        scenarioPlannerAgentProvider.overrideWithValue(mockPlanner),
        voiceTutorAgentProvider.overrideWith(() => fakeTutorAgent),
        voiceDirectorAgentProvider.overrideWith(() => fakeDirectorAgent ?? FakeVoiceDirectorAgent()),
        topicPreparationAgentProvider
            .overrideWith(() => FakeTopicPreparationAgent(topicState ?? const TopicPreparationState())),
      ],
      child: MaterialApp(
        theme: AppTheme.darkTheme,
        home: const CallScreen(),
      ),
    );
  }

  group('CallScreen Widget Tests', () {
    testWidgets('renders idle state with header and mode tabs, without wave or start button',
        (WidgetTester tester) async {
      configureViewport(tester);
      final fakeAgent = FakeVoiceTutorAgent(VoiceTutorState(status: TutorState.idle));

      await tester.pumpWidget(buildTestWidget(fakeTutorAgent: fakeAgent));
      await tester.pump(const Duration(milliseconds: 300));

      // Nadpis bez klidné vlny
      expect(find.text('Hovor'), findsOneWidget);
      expect(find.byType(FluidVoiceWave), findsNothing);

      // Seznam druhů hovoru
      expect(find.text('Druh hovoru'), findsOneWidget);
      expect(find.text('Připravené téma'), findsOneWidget);
      expect(find.text('Lekce s kartičkami'), findsOneWidget);
      expect(find.text('Scénář'), findsOneWidget);
      expect(find.text('Volný pokec'), findsOneWidget);

      // Tlačítko Začít hovor na ploše není (hovor se spouští z navigace)
      expect(find.text('Začít hovor'), findsNothing);
      expect(find.byKey(const ValueKey('call_duration_timer')), findsNothing);

      await drainTimers(tester);
    });

    testWidgets('switches mode tabs in idle state', (WidgetTester tester) async {
      configureViewport(tester);
      final fakeAgent = FakeVoiceTutorAgent(VoiceTutorState(status: TutorState.idle));

      await tester.pumpWidget(buildTestWidget(fakeTutorAgent: fakeAgent));
      await tester.pump(const Duration(milliseconds: 300));

      // Výběr scénáře rozbalí scénáře a vlastní zadání
      await tester.tap(find.text('Scénář'));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Vygenerovat scénáře na míru'), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);

      // Volný pokec
      await tester.tap(find.text('Volný pokec'));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.textContaining('Žádný scénář ani předem dané téma'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);

      // Zpět na připravené téma
      await tester.tap(find.text('Připravené téma'));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.textContaining('Žádný scénář ani předem dané téma'), findsNothing);

      await drainTimers(tester);
    });

    group('scenarios', () {
      late ScenarioRepository scenarios;
      late Scenario own;

      Future<void> plan(String title) => scenarios.replaceScenarios([
            Scenario(
              id: 0,
              externalId: 'planned',
              title: title,
              description: 'Popis',
              tutorInstruction: 'Act as a receptionist',
              difficulty: 'easy',
              isUsed: false,
              createdAt: DateTime(2026, 12, 25),
            )
          ]);

      setUp(() async {
        scenarios = ScenarioRepository(db);
        own = await scenarios.insertScenario(
          title: 'Reklamace bot',
          description: 'Vrať v obchodě boty, které se rozlepily.',
          tutorInstruction: 'Act as a shop assistant',
        );
        await plan('V hotelu');
        when(() => mockPlanner.deleteCustomScenario(any())).thenAnswer(
            (invocation) => scenarios.deleteScenario(invocation.positionalArguments.single as int));
      });

      Future<void> settle(WidgetTester tester) async {
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 300));
        }
      }

      testWidgets('only the scenario the student made up can be deleted, and the selection goes with it',
          (WidgetTester tester) async {
        configureViewport(tester);
        final fakeAgent = FakeVoiceTutorAgent(VoiceTutorState(status: TutorState.idle));
        await tester.pumpWidget(buildTestWidget(fakeTutorAgent: fakeAgent));
        await settle(tester);
        await tester.tap(find.text('Scénář'));
        await settle(tester);
        await tester.tap(find.textContaining('Reklamace bot'));
        await settle(tester);
        expect(fakeAgent.state.selectedScenarioId, own.id);

        // Naplánovaný scénář tlačítko nemá, vymění ho „Přeplánovat“
        expect(find.textContaining('V hotelu'), findsOneWidget);
        expect(find.byTooltip('Smazat scénář'), findsOneWidget);

        await tester.tap(find.byTooltip('Smazat scénář'));
        await settle(tester);
        await tester.tap(find.text('Zrušit'));
        await settle(tester);
        verifyNever(() => mockPlanner.deleteCustomScenario(any()));
        expect(fakeAgent.state.selectedScenarioId, own.id);

        await tester.tap(find.byTooltip('Smazat scénář'));
        await settle(tester);
        expect(find.text('Opravdu chceš trvale smazat „Reklamace bot“?'), findsOneWidget);
        await tester.tap(find.text('Smazat'));
        await settle(tester);
        verify(() => mockPlanner.deleteCustomScenario(own.id)).called(1);
        expect(find.textContaining('Reklamace bot'), findsNothing);
        expect(find.textContaining('V hotelu'), findsOneWidget);
        // Hovor by jinak začal scénářem, který už v nabídce není
        expect(fakeAgent.state.selectedScenarioId, 0);

        await drainTimers(tester);
      });

      testWidgets('new planning drops the selection of a replaced scenario but keeps the student\'s own',
          (WidgetTester tester) async {
        configureViewport(tester);
        final fakeAgent = FakeVoiceTutorAgent(VoiceTutorState(status: TutorState.idle));
        await tester.pumpWidget(buildTestWidget(fakeTutorAgent: fakeAgent));
        await settle(tester);
        await tester.tap(find.text('Scénář'));
        await settle(tester);

        await tester.tap(find.textContaining('Reklamace bot'));
        await tester.runAsync(() => plan('Na letišti'));
        await settle(tester);
        expect(fakeAgent.state.selectedScenarioId, own.id);

        await tester.tap(find.textContaining('Na letišti'));
        await tester.runAsync(() => plan('V kavárně'));
        await settle(tester);
        expect(find.textContaining('V kavárně'), findsOneWidget);
        expect(fakeAgent.state.selectedScenarioId, 0);

        await drainTimers(tester);
      });

      testWidgets('the call shows the name of the scenario and new planning does not take it away',
          (WidgetTester tester) async {
        configureViewport(tester);
        final fakeAgent = FakeVoiceTutorAgent(VoiceTutorState(
          status: TutorState.listening,
          selectedScenarioId: own.id,
          scenarioContext: own.tutorInstruction,
        ));
        await tester.pumpWidget(buildTestWidget(fakeTutorAgent: fakeAgent));
        await settle(tester);
        expect(find.text('Reklamace bot'), findsOneWidget);

        await tester.runAsync(() => scenarios.deleteScenario(own.id));
        await settle(tester);
        expect(fakeAgent.state.selectedScenarioId, own.id);
        expect(fakeAgent.state.scenarioContext, 'Act as a shop assistant');

        await drainTimers(tester);
      });
    });

    testWidgets('the lesson tab shows today\'s cards and selects the lesson for the next call',
        (WidgetTester tester) async {
      configureViewport(tester);
      Flashcard card(int id, String front, String back) => Flashcard(
            id: id,
            frontText: front,
            backText: back,
            explanation: '',
            errorType: 'vocabulary',
            intervalDays: 1,
            repetitionCount: 0,
            masteryScore: 0,
            nextReviewAt: DateTime(2026, 11, 1),
            createdAt: DateTime(2026, 11, 1),
          );
      final fakeAgent = FakeVoiceTutorAgent(VoiceTutorState(status: TutorState.idle));

      await tester.pumpWidget(buildTestWidget(
        fakeTutorAgent: fakeAgent,
        dueCards: [
          card(7, 'vzít si volno', 'take a sick day'),
          card(2, 'zábavný', 'fun'),
          // Celou větu lekce neprojde
          card(8, 'Čím začneme?', 'To start things off, what is your first sentence?'),
        ],
      ));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Lekce s kartičkami'));
      await tester.pump(const Duration(milliseconds: 300));

      // Záložka se načte až po animaci přepnutí
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(fakeAgent.state.lessonMode, isTrue);
      expect(find.text('Projdeme 2 výrazy z tvých kartiček'), findsOneWidget);
      expect(find.textContaining('Tutor ti ke každému řekne krátkou větu česky'), findsOneWidget);
      expect(find.text('vzít si volno'), findsOneWidget);
      expect(find.text('zábavný'), findsOneWidget);
      expect(find.text('Čím začneme?'), findsNothing);

      await tester.tap(find.text('Připravené téma'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(fakeAgent.state.lessonMode, isFalse);

      await drainTimers(tester);
    });

    testWidgets('the list of call types fits a narrow phone', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3.0; // 360 dp
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final fakeAgent = FakeVoiceTutorAgent(VoiceTutorState(status: TutorState.idle));

      await tester.pumpWidget(buildTestWidget(fakeTutorAgent: fakeAgent));
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(find.text('Lekce s kartičkami'), findsOneWidget);

      await drainTimers(tester);
    });

    testWidgets('during a lesson the progress is shown', (WidgetTester tester) async {
      configureViewport(tester);
      final card = ConversationCard(id: 7, czech: 'vzít si volno', english: 'take a sick day');
      final fakeAgent = FakeVoiceTutorAgent(VoiceTutorState(
        status: TutorState.listening,
        lessonCards: [card, ConversationCard(id: 11, czech: 'jednou týdně', english: 'once a week')],
        completedCards: [card],
      ));

      await tester.pumpWidget(buildTestWidget(fakeTutorAgent: fakeAgent));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Lekce: 1/2 výrazů'), findsOneWidget);

      await drainTimers(tester);
    });

    testWidgets('the header shows the topic the call started with, not the one chosen for the next call',
        (WidgetTester tester) async {
      configureViewport(tester);
      final fakeAgent = FakeVoiceTutorAgent(VoiceTutorState(status: TutorState.listening, topicTitle: 'Tygr z Indie'));
      final next = PreparedTopic(
        title: 'Pěstování bylinek',
        openerEn: 'How are your herbs doing?',
        rationale: '',
        preparedAt: DateTime(2026, 11, 1),
      );

      await tester.pumpWidget(buildTestWidget(
        fakeTutorAgent: fakeAgent,
        topicState: TopicPreparationState(selection: TopicSelection(topics: {TopicKind.past: next})),
      ));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Tygr z Indie'), findsOneWidget);
      expect(find.text('Pěstování bylinek'), findsNothing);

      await drainTimers(tester);
    });

    testWidgets('while a new topic is prepared the current one stays visible',
        (WidgetTester tester) async {
      // Při přetížených modelech trvala příprava skoro minutu a záložka ukazovala jen
      // načítání, i když hovor mezitím použije dosavadní téma
      configureViewport(tester);
      final fakeAgent = FakeVoiceTutorAgent(VoiceTutorState(status: TutorState.idle));
      final topic = PreparedTopic(
        title: 'Pěstování bylinek',
        openerEn: 'How are your herbs doing?',
        rationale: '',
        preparedAt: DateTime(2026, 11, 1),
      );

      await tester.pumpWidget(buildTestWidget(
        fakeTutorAgent: fakeAgent,
        topicState: TopicPreparationState(
          selection: TopicSelection(topics: {TopicKind.past: topic}),
          preparing: const {TopicKind.past},
        ),
      ));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Pěstování bylinek'), findsOneWidget);
      expect(find.text('Připravuji nové…'), findsOneWidget);
      expect(find.text('Jiné téma'), findsNothing);

      await drainTimers(tester);
    });

    testWidgets('a failed topic preparation shows a note under the current topic',
        (WidgetTester tester) async {
      // 24. 11. při přetížení Gemini zmizelo načítání a nic neříkalo, že nové téma nevzniklo
      configureViewport(tester);
      final fakeAgent = FakeVoiceTutorAgent(VoiceTutorState(status: TutorState.idle));
      final topic = PreparedTopic(
        title: 'Pěstování bylinek',
        openerEn: 'How are your herbs doing?',
        rationale: '',
        preparedAt: DateTime(2026, 11, 1),
      );

      await tester.pumpWidget(buildTestWidget(
        fakeTutorAgent: fakeAgent,
        topicState: TopicPreparationState(
          selection: TopicSelection(topics: {TopicKind.past: topic}),
          errors: const {TopicKind.past: 'Nové téma se nepřipravilo.'},
        ),
      ));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Pěstování bylinek'), findsOneWidget);
      expect(find.text('Jiné téma'), findsOneWidget);
      expect(find.text('Nové téma se nepřipravilo.'), findsOneWidget);

      await drainTimers(tester);
    });

    testWidgets('one topic from the past, one random and one from the news are offered on a narrow phone',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3.0; // 360 dp
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final now = DateTime.now();
      final fakeAgent = FakeVoiceTutorAgent(VoiceTutorState(status: TutorState.idle));

      await tester.pumpWidget(buildTestWidget(
        fakeTutorAgent: fakeAgent,
        topicState: TopicPreparationState(
          selection: TopicSelection(topics: {
            TopicKind.past: PreparedTopic(
              title: 'Jak se má kocour Macek po návštěvě veterináře a co všechno už zase jí',
              openerEn: 'How is Macek doing?',
              rationale: '',
              preparedAt: now,
              areaId: 'zvirata',
              lesson: PastLesson(
                sessionId: 42,
                startedAt: DateTime(2026, 12, 4, 21),
                topic: 'Kocour Macek a jeho zvyky',
                summary: '',
              ),
            ),
            TopicKind.news: PreparedTopic(
              kind: TopicKind.news,
              title: 'Uprchlý tygr',
              openerEn: 'Have you heard about the escaped tiger?',
              rationale: '',
              preparedAt: now,
              news: TopicNews(
                headline: 'Escaped tiger recaptured alive in India',
                summary: 'A tiger was on the loose for a week.',
                source: 'BBC News',
                link: 'https://example.com/tiger',
                publishedAt: now,
              ),
            ),
          }),
          errors: const {TopicKind.random: 'Nové téma se nepřipravilo.'},
        ),
      ));
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(find.text('Z minulých lekcí · 4. 12.'), findsOneWidget);
      expect(find.text('Ze zpráv · BBC News, dnes'), findsOneWidget);
      // Náhodné téma se nepřipravilo: je vidět proč a jde zkusit znovu
      expect(find.text('Náhodné'), findsOneWidget);
      expect(find.text('Nové téma se nepřipravilo.'), findsOneWidget);
      expect(find.text('Připravit'), findsOneWidget);
      // Úvodní větu a výměnu ukazuje jen vybrané téma
      expect(find.text('„How is Macek doing?“'), findsOneWidget);
      expect(find.text('„Have you heard about the escaped tiger?“'), findsNothing);

      await tester.ensureVisible(find.text('Uprchlý tygr'));
      await tester.tap(find.text('Uprchlý tygr'));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('„Have you heard about the escaped tiger?“'), findsOneWidget);
      expect(find.text('„How is Macek doing?“'), findsNothing);
      expect(find.text('Jiná zpráva'), findsOneWidget);

      await drainTimers(tester);
    });

    group('the chat during a call', () {
      ChatMessage message(int i, {int words = 6}) => ChatMessage(
            'Zpráva $i ${List.filled(words, 'slovo').join(' ')}',
            isUser: i.isOdd,
            timestamp: DateTime(2026, 12, 13, 18, 0, i),
          );
      final chat = [for (var i = 0; i < 12; i++) message(i)];

      ScrollPosition chatPosition(WidgetTester tester) => tester
          .state<ScrollableState>(find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)))
          .position;

      /// Nechá doběhnout posun (kurzor bliká pořád, takže pumpAndSettle nejde použít).
      Future<void> settle(WidgetTester tester) async {
        for (var i = 0; i < 40; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

      Future<FakeVoiceTutorAgent> startCall(WidgetTester tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 3.0; // 360 × 800 dp
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final agent = FakeVoiceTutorAgent(VoiceTutorState(status: TutorState.listening, messages: chat.take(2).toList()));
        await tester.pumpWidget(buildTestWidget(fakeTutorAgent: agent));
        for (var i = 3; i <= chat.length; i++) {
          agent.state = agent.state.copyWith(messages: chat.take(i).toList());
          await settle(tester);
        }
        return agent;
      }

      testWidgets('follows a long reply', (tester) async {
        // Od 24. 11. stačila jedna replika vyšší než 140 px a chat se do konce hovoru neposouval
        final agent = await startCall(tester);
        expect(chatPosition(tester).extentAfter, lessThan(1));

        agent.state = agent.state.copyWith(messages: [...chat, message(12, words: 80)]);
        await settle(tester);
        expect(chatPosition(tester).extentAfter, lessThan(1));

        // Živý přepis přirůstá rychleji, než jeden posun doběhne (tady asi 90 znaků za sekundu,
        // řeč jich má kolem patnácti), a konec přitom zůstává na dohled
        for (var words = 1; words <= 40; words++) {
          agent.state = agent.state.copyWith(currentTranscript: 'Tudor mluví. ' * words);
          await tester.pump(const Duration(milliseconds: 75));
          await tester.pump(const Duration(milliseconds: 75));
          expect(chatPosition(tester).extentAfter, lessThan(80));
        }
        await settle(tester);
        expect(chatPosition(tester).extentAfter, lessThan(1));

        await drainTimers(tester);
      });

      testWidgets('the words of the student grow in the bubble where the finished message stays', (tester) async {
        final agent = await startCall(tester);
        final messages = agent.state.messages;

        agent.state = agent.state.copyWith(studentTranscript: 'Yesterday I');
        await settle(tester);
        expect(find.text('Yesterday'), findsOneWidget);
        expect(chatPosition(tester).extentAfter, lessThan(1));

        agent.state = agent.state.copyWith(studentTranscript: 'Yesterday I visited my grandmother');
        await settle(tester);
        final growing = tester.getRect(find.text('grandmother'));

        // Pauza uprostřed věty: text zůstává
        agent.state = agent.state.copyWith(status: TutorState.paused);
        await settle(tester);
        expect(tester.getRect(find.text('grandmother')), growing);

        agent.state = agent.state.copyWith(
          status: TutorState.thinking,
          studentTranscript: '',
          messages: [...messages, ChatMessage('Yesterday I visited my grandmother', isUser: true)],
        );
        await settle(tester);
        expect(tester.getRect(find.text('grandmother')), growing);

        await drainTimers(tester);
      });

      testWidgets('stays at the end when a message is corrected or a tip takes part of the screen', (tester) async {
        final agent = await startCall(tester);

        // Opravný přepis nahradí text poslední repliky delším, počet zpráv se nezmění
        agent.state = agent.state.copyWith(messages: [...chat.take(11), message(11, words: 60)]);
        await settle(tester);
        expect(chatPosition(tester).extentAfter, lessThan(1));

        final container = ProviderScope.containerOf(tester.element(find.byType(CallScreen)));
        final director = container.read(voiceDirectorAgentProvider.notifier) as FakeVoiceDirectorAgent;
        director.state = director.state.copyWith(currentTip: 'Zkus říct, co bys udělal ty. ' * 6);
        await settle(tester);
        expect(chatPosition(tester).extentAfter, lessThan(1));

        await drainTimers(tester);
      });

      testWidgets('leaves a student who scrolled up alone until they return to the end', (tester) async {
        final agent = await startCall(tester);

        await tester.drag(find.byType(ListView), const Offset(0, 300));
        await settle(tester);
        final reading = chatPosition(tester).pixels;
        expect(chatPosition(tester).extentAfter, greaterThan(150));

        agent.state = agent.state.copyWith(messages: [...chat, message(12, words: 40)]);
        await settle(tester);
        expect(chatPosition(tester).pixels, reading);

        await tester.drag(find.byType(ListView), const Offset(0, -2000));
        await settle(tester);
        agent.state = agent.state.copyWith(messages: [...chat, message(12, words: 40), message(13, words: 40)]);
        await settle(tester);
        expect(chatPosition(tester).extentAfter, lessThan(1));

        await drainTimers(tester);
      });
    });

    testWidgets('displays active call controls, wave and messages in active state',
        (WidgetTester tester) async {
      configureViewport(tester);
      final activeMessages = [
        ChatMessage(
          'Good morning Tudor!',
          isUser: true,
          timestamp: DateTime.now().subtract(const Duration(seconds: 10)),
        ),
        ChatMessage(
          'Good morning! How are you feeling today?',
          isUser: false,
          timestamp: DateTime.now().subtract(const Duration(seconds: 5)),
        ),
      ];

      final fakeAgent = FakeVoiceTutorAgent(
        VoiceTutorState(
          status: TutorState.speaking,
          messages: activeMessages,
        ),
      );

      await tester.pumpWidget(buildTestWidget(fakeTutorAgent: fakeAgent));
      await tester.pump(const Duration(milliseconds: 300));

      // In active state, wave, timer, stop and pause buttons should be visible
      expect(find.byType(FluidVoiceWave), findsOneWidget);
      expect(find.byKey(const ValueKey('call_duration_timer')), findsOneWidget);
      expect(find.text('00:00'), findsOneWidget);
      expect(find.byIcon(Icons.stop_rounded), findsOneWidget);
      expect(find.byIcon(Icons.pause_rounded), findsOneWidget);

      expect(find.byType(ChatBubble), findsNWidgets(2));
      expect(find.text('Tudor!'), findsOneWidget);
      expect(find.text('morning!'), findsOneWidget);

      await drainTimers(tester);
    });

    testWidgets('tracks elapsed call duration in header and pauses on paused status',
        (WidgetTester tester) async {
      configureViewport(tester);
      final fakeAgent = FakeVoiceTutorAgent(
        VoiceTutorState(status: TutorState.listening),
      );

      await tester.pumpWidget(buildTestWidget(fakeTutorAgent: fakeAgent));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byKey(const ValueKey('call_duration_timer')), findsOneWidget);
      expect(find.text('00:00'), findsOneWidget);

      await tester.pump(const Duration(seconds: 5));
      expect(find.text('00:05'), findsOneWidget);

      // Pozastavení zastaví přičítání času
      await tester.tap(find.byIcon(Icons.pause_rounded));
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));
      expect(find.text('00:05'), findsOneWidget);

      await drainTimers(tester);
    });

    testWidgets('pauses and stops session from active call controls',
        (WidgetTester tester) async {
      configureViewport(tester);
      final fakeAgent = FakeVoiceTutorAgent(
        VoiceTutorState(status: TutorState.listening),
      );

      await tester.pumpWidget(buildTestWidget(fakeTutorAgent: fakeAgent));
      await tester.pump(const Duration(milliseconds: 300));

      // Tap pause button
      final pauseButton = find.byIcon(Icons.pause_rounded);
      expect(pauseButton, findsOneWidget);
      await tester.tap(pauseButton);
      await tester.pump(const Duration(milliseconds: 300));

      expect(fakeAgent.pauseSessionCalled, isTrue);

      // Tap stop button
      final stopButton = find.byIcon(Icons.stop_rounded);
      expect(stopButton, findsOneWidget);
      await tester.tap(stopButton);
      await tester.pump(const Duration(milliseconds: 300));

      expect(fakeAgent.stopSessionReason, isNotNull);

      await drainTimers(tester);
    });

    testWidgets('displays error card when errorMessage is present in tutorState',
        (WidgetTester tester) async {
      configureViewport(tester);
      final fakeAgent = FakeVoiceTutorAgent(
        VoiceTutorState(
          status: TutorState.error,
          errorMessage: 'Nepodařilo se připojit k mikrofonu.',
        ),
      );

      await tester.pumpWidget(buildTestWidget(fakeTutorAgent: fakeAgent));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Nepodařilo se připojit k mikrofonu.'), findsOneWidget);

      await drainTimers(tester);
    });

    testWidgets('renders director tip banner in active call and dismisses on close tap',
        (WidgetTester tester) async {
      configureViewport(tester);
      final fakeTutor = FakeVoiceTutorAgent(
        VoiceTutorState(
          status: TutorState.listening,
          messages: [
            ChatMessage('I really enjoy cycling in Prague.', isUser: true),
            ChatMessage('Prague has wonderful bike trails along the river!', isUser: false),
          ],
        ),
      );
      final fakeDirector = FakeVoiceDirectorAgent(
        const VoiceDirectorState(currentTip: 'Ask Tudor: Do you have a pet?'),
      );

      await tester.pumpWidget(buildTestWidget(
        fakeTutorAgent: fakeTutor,
        fakeDirectorAgent: fakeDirector,
      ));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Ask Tudor: Do you have a pet?'), findsOneWidget);
      expect(find.byIcon(Icons.lightbulb_outline_rounded), findsOneWidget);

      final closeButton = find.byIcon(Icons.close_rounded);
      expect(closeButton, findsOneWidget);
      await tester.tap(closeButton);
      await tester.pump(const Duration(milliseconds: 300));

      expect(fakeDirector.dismissTipCalled, isTrue);

      await drainTimers(tester);
    });
  });
}
