import 'dart:async';

import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:mocktail/mocktail.dart';
import 'package:aj_tudor/services/agents/voice_tutor_agent.dart';
import 'package:aj_tudor/services/gemini/gemini_live_client.dart';
import 'package:aj_tudor/services/gemini/live_caption_client.dart';
import 'package:aj_tudor/services/gemini/speech_transcription_service.dart';
import 'package:aj_tudor/services/prompt/live_tutor_prompts.dart';
import 'package:aj_tudor/services/audio/audio_session_controller.dart';
import 'package:aj_tudor/data/repositories/flashcard_repository.dart';
import 'package:aj_tudor/data/repositories/profile_repository.dart';
import 'package:aj_tudor/data/repositories/scenario_repository.dart';
import 'package:aj_tudor/data/repositories/session_repository.dart';
import 'package:aj_tudor/services/gemini/gemini_providers.dart';
import 'package:aj_tudor/data/data_providers.dart';
import 'package:aj_tudor/core/config_providers.dart';
import 'package:aj_tudor/services/agents/memory_manager_agent.dart';
import 'package:aj_tudor/services/system/wakelock_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:aj_tudor/core/failure.dart';
import 'package:aj_tudor/core/utils/result.dart';
import 'package:aj_tudor/data/database/app_database.dart';
import 'package:aj_tudor/data/models/chat_message.dart';
import 'package:aj_tudor/services/agents/topic_preparation_agent.dart';
import 'package:aj_tudor/services/agents/voice_director_agent.dart';
import 'package:aj_tudor/services/agents/voice_tutor/conversation_cards.dart';
import 'package:aj_tudor/services/agents/voice_tutor/lesson_card_judge.dart';
import 'package:aj_tudor/services/topics/topic_planner.dart';
import 'package:aj_tudor/data/repositories/topic_history_repository.dart';
import 'package:aj_tudor/data/models/topic_record.dart';

class MockGeminiLiveClient extends Mock implements GeminiLiveClient {}
class MockAudioSessionController extends Mock implements AudioSessionController {}
class MockSessionRepository extends Mock implements SessionRepository {}
class MockProfileRepository extends Mock implements ProfileRepository {}
class MockFlashcardRepository extends Mock implements FlashcardRepository {}
class MockScenarioRepository extends Mock implements ScenarioRepository {}
class MockMemoryManagerAgent extends Mock implements MemoryManagerAgent {}
class MockWakelockService extends Mock implements WakelockService {}
class MockSharedPreferences extends Mock implements SharedPreferences {}
class MockSpeechTranscriber extends Mock implements SpeechTranscriptionService {}
class MockFlutterSecureStorage extends Mock implements FlutterSecureStorage {}
class MockTopicHistoryRepository extends Mock implements TopicHistoryRepository {}

/// Režisér, který neanalyzuje, jen si schová callbacky pro předání rady.
class _CapturingDirector extends VoiceDirectorAgent {
  final List<void Function(String whisper, ConversationCard? card)> whisperCallbacks = [];
  final List<List<ConversationCard>> cardPools = [];
  final List<TopicPlan?> topicPlans = [];

  @override
  Future<void> onTurnCompleted({
    required int sessionId,
    required List<ChatMessage> messages,
    required String targetLevel,
    required String? userFacts,
    required String? recentTopics,
    required void Function(String whisper, ConversationCard? card) onWhisperReady,
    List<ConversationCard> cards = const [],
    TopicPlan? topicPlan,
    String? scenarioContext,
  }) async {
    whisperCallbacks.add(onWhisperReady);
    cardPools.add(cards);
    topicPlans.add(topicPlan);
  }
}

/// Rozhodčí lekce, který kartičku [answer] uzná, a pamatuje si, na co se ho ptali.
class _FakeLessonJudge extends LessonCardJudge {
  _FakeLessonJudge(this.answer) : super(null);

  int? answer;
  final List<String> asked = [];

  @override
  Future<ConversationCard?> judge({
    required List<ConversationCard> remaining,
    required List<String> recentTutorLines,
    required String studentText,
  }) async {
    asked.add(studentText);
    return remaining.where((c) => c.id == answer).firstOrNull;
  }
}

/// Nabídka témat, která jen počítá, kolikrát se měla doplnit.
class _FakeTopicPreparation extends TopicPreparationAgent {
  int prepareCalls = 0;

  @override
  TopicPreparationState build() => const TopicPreparationState();

  @override
  Future<void> prepareTopics() async => prepareCalls++;
}

class _FakeCaption extends LiveCaption {
  String said = '';

  @override
  String get text => said;
}

/// Průběžný přepis bez sítě: test určuje, co je z řeči zatím slyšet.
class _FakeCaptions extends Fake implements LiveCaptionClient {
  final List<_FakeCaption> started = [];
  final List<List<int>> audio = [];
  bool isOpen = false;

  @override
  void Function(LiveCaption caption)? onChanged;

  @override
  void connect() {}

  @override
  void disconnect() => isOpen = false;

  @override
  LiveCaption start() {
    isOpen = true;
    audio.clear();
    started.add(_FakeCaption());
    return started.last;
  }

  @override
  void addAudio(List<int> pcm16) {
    if (isOpen) audio.add(pcm16);
  }

  @override
  void end() => isOpen = false;

  /// Z řeči, která začala jako [index] (jinak z poslední), je zatím slyšet [text].
  void hears(String text, {int? index}) {
    final caption = started[index ?? started.length - 1];
    caption.said = text;
    onChanged?.call(caption);
  }
}

/// Kartička na dnešní opakování.
Flashcard _dueCard(int id, String front, String back, {String type = 'vocabulary'}) => Flashcard(
      id: id,
      frontText: front,
      backText: back,
      explanation: '',
      errorType: type,
      intervalDays: 1,
      repetitionCount: 0,
      masteryScore: 0,
      nextReviewAt: DateTime(2026, 11, 1),
      createdAt: DateTime(2026, 11, 1),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  
  late ProviderContainer container;
  late List<Override> overrides;
  late MockGeminiLiveClient mockClient;
  late MockAudioSessionController mockAudio;
  late MockSessionRepository mockRepo;
  late MockProfileRepository mockProfileRepo;
  late MockFlashcardRepository mockFlashcardRepo;
  late MockScenarioRepository mockScenarioRepo;
  late MockMemoryManagerAgent mockMemory;
  late MockWakelockService mockWakelock;
  late MockSharedPreferences mockPrefs;
  late MockFlutterSecureStorage mockStorage;
  late MockSpeechTranscriber mockTranscriber;
  late MockTopicHistoryRepository mockTopicHistory;

  setUpAll(() {
    registerFallbackValue(DateTime(2000));
    registerFallbackValue(<int>[]);
  });

  setUp(() {
    mockClient = MockGeminiLiveClient();
    mockAudio = MockAudioSessionController();
    mockRepo = MockSessionRepository();
    mockProfileRepo = MockProfileRepository();
    mockMemory = MockMemoryManagerAgent();
    mockWakelock = MockWakelockService();
    mockPrefs = MockSharedPreferences();
    mockStorage = MockFlutterSecureStorage();
    mockTranscriber = MockSpeechTranscriber();
    mockTopicHistory = MockTopicHistoryRepository();
    // Evidence témat je prázdná: plánovač nabídne nové oblasti
    when(() => mockTopicHistory.getAll()).thenAnswer((_) async => const []);

    // Setup default responses for mocks
    when(() => mockStorage.read(key: any(named: 'key'))).thenAnswer((_) async => null);
    when(() => mockPrefs.getString(any())).thenReturn(null);
    when(() => mockPrefs.getBool(any())).thenReturn(false);
    
    // Async cleanup methods must return completed futures
    when(() => mockAudio.stop()).thenAnswer((_) async {});
    when(() => mockAudio.stopPlayback()).thenAnswer((_) async {});
    when(() => mockRepo.closeSession(any())).thenAnswer((_) async => Result.success(null));
    when(() => mockRepo.addTranscript(
      sessionId: any(named: 'sessionId'),
      speaker: any(named: 'speaker'),
      content: any(named: 'content'),
      timestamp: any(named: 'timestamp'),
    )).thenAnswer((_) async => Result.success(null));
    when(() => mockMemory.analyzeSession(any())).thenAnswer((_) async => true);
    when(() => mockMemory.unfinishedAnalyses).thenReturn(const []);
    when(() => mockRepo.getRecentCategorizedErrors()).thenAnswer((_) async => []);
    mockFlashcardRepo = MockFlashcardRepository();
    when(() => mockFlashcardRepo.getDueFlashcards()).thenAnswer((_) async => []);
    when(() => mockFlashcardRepo.reviewFlashcard(
          flashcardId: any(named: 'flashcardId'),
          rating: any(named: 'rating'),
        )).thenAnswer((_) async => Result.success(null));
    mockScenarioRepo = MockScenarioRepository();
    when(() => mockScenarioRepo.markScenarioUsed(any())).thenAnswer((_) async {});
    // Ruční detekce řeči a opravný přepis (bez API klíče přepis nevrátí nic)
    when(() => mockClient.sendActivityStart()).thenReturn(true);
    when(() => mockClient.sendActivityEnd()).thenReturn(true);
    when(() => mockTranscriber.transcribe(any(), previousTutorLine: any(named: 'previousTutorLine')))
        .thenAnswer((_) async => null);
    // disconnect might be called
    when(() => mockClient.disconnect()).thenAnswer((_) {});
    when(() => mockClient.isConnected).thenReturn(true);
    // Souvislý hovor je vypnutý: nové spojení na předchozí nenavazuje
    when(() => mockClient.resumedSession).thenReturn(false);

    overrides = [
        geminiLiveClientProvider.overrideWithValue(mockClient),
        audioSessionControllerProvider.overrideWithValue(mockAudio),
        sessionRepositoryProvider.overrideWithValue(mockRepo),
        profileRepositoryProvider.overrideWithValue(mockProfileRepo),
        flashcardRepositoryProvider.overrideWithValue(mockFlashcardRepo),
        scenarioRepositoryProvider.overrideWithValue(mockScenarioRepo),
        memoryManagerAgentProvider.overrideWithValue(mockMemory),
        wakelockServiceProvider.overrideWithValue(mockWakelock),
        sharedPreferencesProvider.overrideWithValue(mockPrefs),
        secureStorageProvider.overrideWithValue(mockStorage),
        speechTranscriptionServiceProvider.overrideWithValue(mockTranscriber),
        topicHistoryRepositoryProvider.overrideWithValue(mockTopicHistory),
      ];
    container = ProviderContainer(overrides: overrides);
  });

  tearDown(() {
    try {
      container.dispose();
    } catch (_) {}
  });

  test('Initial state is idle', () {
    final state = container.read(voiceTutorAgentProvider);
    expect(state.status, TutorState.idle);
    expect(state.messages, isEmpty);
  });

  test('selectScenario updates state', () {
    final agent = container.read(voiceTutorAgentProvider.notifier);
    agent.selectScenario(1, 'Test context');
    
    final state = container.read(voiceTutorAgentProvider);
    expect(state.selectedScenarioId, 1);
    expect(state.scenarioContext, 'Test context');
  });

  test('selectScenario can select and then clear scenario and free talk', () {
    final agent = container.read(voiceTutorAgentProvider.notifier);
    
    // 1. Zvolíme volný režim
    agent.selectScenario(-1, '__free_talk__');
    var state = container.read(voiceTutorAgentProvider);
    expect(state.selectedScenarioId, -1);
    expect(state.scenarioContext, '__free_talk__');

    // 2. Vynulujeme scénář
    agent.selectScenario(0, '');
    state = container.read(voiceTutorAgentProvider);
    expect(state.selectedScenarioId, isNull);
    expect(state.scenarioContext, isNull);

    // 3. Zvolíme konkrétní scénář
    agent.selectScenario(42, 'Roleplay at hotel');
    state = container.read(voiceTutorAgentProvider);
    expect(state.selectedScenarioId, 42);
    expect(state.scenarioContext, 'Roleplay at hotel');

    // 4. Opět vynulujeme
    agent.selectScenario(0, '');
    state = container.read(voiceTutorAgentProvider);
    expect(state.selectedScenarioId, isNull);
    expect(state.scenarioContext, isNull);
  });

  test('onUserTranscriptReceived correctly concatenates sub-word tokens', () async {
    Function(String)? userTranscriptCallback;

    when(() => mockRepo.startNewSession()).thenAnswer((_) async => Result.success(123));
    when(() => mockProfileRepo.getUserProfile()).thenAnswer((_) async => null);
    when(() => mockRepo.addTranscript(
      sessionId: any(named: 'sessionId'),
      speaker: any(named: 'speaker'),
      content: any(named: 'content'),
    )).thenAnswer((_) async {
      return Result.success(null);
    });
    final startExpectation = when(() => mockAudio.start(onAudioChunk: any(named: 'onAudioChunk')));
    startExpectation.thenAnswer((_) async {});
    when(() => mockClient.connect(
      modelName: any(named: 'modelName'),
      systemPrompt: any(named: 'systemPrompt'),
      voiceName: any(named: 'voiceName'),
    )).thenAnswer((_) {
      return;
    });

    // Intercept setter for onUserTranscriptReceived
    when(() => mockClient.onUserTranscriptReceived = any()).thenAnswer((invocation) => 
        userTranscriptCallback = invocation.positionalArguments[0] as Function(String)?);

    final agent = container.read(voiceTutorAgentProvider.notifier);
    await agent.startSession();

    expect(userTranscriptCallback, isNotNull);

    // Simulate Gemini sending sub-word tokens: " Hi", "s", " fa", "vorite"
    userTranscriptCallback!(' Hi');
    userTranscriptCallback!('s');
    userTranscriptCallback!(' fa');
    userTranscriptCallback!('vorite');

    final state = container.read(voiceTutorAgentProvider);
    expect(state.messages.length, 1);
    expect(state.messages.first.text, 'His favorite');
  });

  test('reconnection restores context and returns to listening state', () async {
    Function(bool)? connectionStatusCallback;

    when(() => mockRepo.startNewSession()).thenAnswer((_) async => Result.success(123));
    when(() => mockProfileRepo.getUserProfile()).thenAnswer((_) async => null);
    when(() => mockAudio.start(onAudioChunk: any(named: 'onAudioChunk'))).thenAnswer((_) async {});
    when(() => mockClient.connect(
      modelName: any(named: 'modelName'),
      systemPrompt: any(named: 'systemPrompt'),
      voiceName: any(named: 'voiceName'),
    )).thenAnswer((_) {});
    when(() => mockClient.sendClientContent(
      role: any(named: 'role'),
      text: any(named: 'text'),
      turnComplete: any(named: 'turnComplete'),
    )).thenAnswer((_) {});

    when(() => mockClient.onConnectionStatusChanged = any()).thenAnswer((invocation) => 
        connectionStatusCallback = invocation.positionalArguments[0] as Function(bool)?);

    final agent = container.read(voiceTutorAgentProvider.notifier);
    await agent.startSession();

    expect(connectionStatusCallback, isNotNull);

    // Simulate disconnect during active session
    connectionStatusCallback!(false);
    expect(container.read(voiceTutorAgentProvider).status, TutorState.reconnecting);

    // Simulate successful reconnect
    connectionStatusCallback!(true);
    expect(container.read(voiceTutorAgentProvider).status, TutorState.listening);
  });

  test('forceTopicChange immediately prompts model with turnComplete: true and enters thinking state', () async {
    when(() => mockRepo.startNewSession()).thenAnswer((_) async => Result.success(123));
    when(() => mockProfileRepo.getUserProfile()).thenAnswer((_) async => null);
    when(() => mockAudio.start(onAudioChunk: any(named: 'onAudioChunk'))).thenAnswer((_) async {});
    when(() => mockClient.connect(
      modelName: any(named: 'modelName'),
      systemPrompt: any(named: 'systemPrompt'),
      voiceName: any(named: 'voiceName'),
    )).thenAnswer((_) {});
    when(() => mockClient.sendClientContent(
      role: any(named: 'role'),
      text: any(named: 'text'),
      turnComplete: any(named: 'turnComplete'),
    )).thenAnswer((_) {});

    final agent = container.read(voiceTutorAgentProvider.notifier);
    await agent.startSession();

    expect(container.read(voiceTutorAgentProvider).status, TutorState.listening);

    agent.forceTopicChange();

    expect(container.read(voiceTutorAgentProvider).status, TutorState.thinking);
    verify(() => mockAudio.stopPlayback()).called(1);
    verify(() => mockClient.sendClientContent(
      role: 'user',
      text: any(named: 'text', that: contains('CRITICAL INSTRUCTION')),
      turnComplete: true,
    )).called(1);
  });

  test('quiet guidance waits for the tutor to finish its turn so it does not cut the tutor off', () async {
    void Function()? turnCompleteCallback;

    when(() => mockRepo.startNewSession()).thenAnswer((_) async => Result.success(123));
    when(() => mockProfileRepo.getUserProfile()).thenAnswer((_) async => null);
    when(() => mockAudio.start(onAudioChunk: any(named: 'onAudioChunk'))).thenAnswer((_) async {});
    when(() => mockAudio.isPlaying).thenReturn(false);
    when(() => mockClient.connect(
      modelName: any(named: 'modelName'),
      systemPrompt: any(named: 'systemPrompt'),
      voiceName: any(named: 'voiceName'),
    )).thenAnswer((_) {});
    when(() => mockClient.sendClientContent(
      role: any(named: 'role'),
      text: any(named: 'text'),
      turnComplete: any(named: 'turnComplete'),
    )).thenAnswer((_) {});
    when(() => mockClient.onTurnComplete = any()).thenAnswer((invocation) =>
        turnCompleteCallback = invocation.positionalArguments[0] as void Function()?);

    final agent = container.read(voiceTutorAgentProvider.notifier);
    await agent.startSession();

    // Rada režiséra dorazí, zatímco tutor mluví – zpráva clientContent by ho utnula
    agent.injectMidSessionGuidance('[DIRECTOR WHISPER] Ask about the garden.');
    verifyNever(() => mockClient.sendClientContent(
      role: any(named: 'role'),
      text: any(named: 'text'),
      turnComplete: any(named: 'turnComplete'),
    ));

    // Tutor domluvil – teprve teď se rada odešle
    expect(turnCompleteCallback, isNotNull);
    turnCompleteCallback!();
    verify(() => mockClient.sendClientContent(
      role: 'user',
      text: any(named: 'text', that: contains('Ask about the garden.')),
      turnComplete: false,
    )).called(1);

    // Fronta je prázdná, další konec tahu už nic neposílá
    turnCompleteCallback!();
    verifyNever(() => mockClient.sendClientContent(
      role: any(named: 'role'),
      text: any(named: 'text'),
      turnComplete: any(named: 'turnComplete'),
    ));
  });

  test('forceTopicChange clears queued pending guidance before switching topic', () async {
    void Function()? turnCompleteCallback;

    when(() => mockRepo.startNewSession()).thenAnswer((_) async => Result.success(123));
    when(() => mockProfileRepo.getUserProfile()).thenAnswer((_) async => null);
    when(() => mockAudio.start(onAudioChunk: any(named: 'onAudioChunk'))).thenAnswer((_) async {});
    when(() => mockAudio.stopPlayback()).thenAnswer((_) async {});
    when(() => mockAudio.isPlaying).thenReturn(false);
    when(() => mockClient.isConnected).thenReturn(true);
    when(() => mockClient.connect(
      modelName: any(named: 'modelName'),
      systemPrompt: any(named: 'systemPrompt'),
      voiceName: any(named: 'voiceName'),
    )).thenAnswer((_) {});
    when(() => mockClient.sendClientContent(
      role: any(named: 'role'),
      text: any(named: 'text'),
      turnComplete: any(named: 'turnComplete'),
    )).thenAnswer((_) {});
    when(() => mockClient.onTurnComplete = any()).thenAnswer((invocation) =>
        turnCompleteCallback = invocation.positionalArguments[0] as void Function()?);

    final agent = container.read(voiceTutorAgentProvider.notifier);
    await agent.startSession();

    // Režisér zařadí našeptání do fronty během předchozího tahu
    agent.injectMidSessionGuidance('[DIRECTOR WHISPER] Old topic whisper.');

    // Změna tématu vyčistí frontu a ihned pošle instrukci pro nové téma
    agent.forceTopicChange(promptImmediateResponse: true);

    verify(() => mockClient.sendClientContent(
      role: 'user',
      text: any(named: 'text', that: isNot(contains('Old topic whisper.'))),
      turnComplete: true,
    )).called(1);

    // Při dalším konci tahu už staré našeptávání nesmí být odesláno
    expect(turnCompleteCallback, isNotNull);
    turnCompleteCallback!();
    verifyNever(() => mockClient.sendClientContent(
      role: any(named: 'role'),
      text: any(named: 'text', that: contains('Old topic whisper.')),
      turnComplete: any(named: 'turnComplete'),
    ));
  });

  test('interruptPlayback stops audio playback and returns state to listening', () async {
    when(() => mockRepo.startNewSession()).thenAnswer((_) async => Result.success(123));
    when(() => mockProfileRepo.getUserProfile()).thenAnswer((_) async => null);
    when(() => mockAudio.start(onAudioChunk: any(named: 'onAudioChunk'))).thenAnswer((_) async {});
    when(() => mockAudio.isPlaying).thenReturn(true);
    when(() => mockAudio.stopPlayback()).thenAnswer((_) async {});
    when(() => mockClient.connect(
      modelName: any(named: 'modelName'),
      systemPrompt: any(named: 'systemPrompt'),
      voiceName: any(named: 'voiceName'),
    )).thenAnswer((_) {});

    Function(String)? textCallback;
    when(() => mockClient.onTextReceived = any()).thenAnswer((invocation) =>
        textCallback = invocation.positionalArguments[0] as Function(String)?);

    final agent = container.read(voiceTutorAgentProvider.notifier);
    await agent.startSession();

    // Tutor starts speaking
    expect(textCallback, isNotNull);
    textCallback!('Hello there student, let me tell you...');
    expect(container.read(voiceTutorAgentProvider).status, TutorState.speaking);

    // Student interrupts tutor
    agent.interruptPlayback();

    verify(() => mockAudio.stopPlayback()).called(1);
    // Zbytek odpovědi, který server ještě pošle, už nesmí zaznít
    verify(() => mockClient.silenceCurrentTurn()).called(1);
    expect(container.read(voiceTutorAgentProvider).status, TutorState.listening);
    expect(container.read(voiceTutorAgentProvider).messages.last.text, 'Hello there student, let me tell you...');
    expect(container.read(voiceTutorAgentProvider).messages.last.isUser, false);
  });

  test('startSession connects the live client once', () async {
    when(() => mockRepo.startNewSession()).thenAnswer((_) async => Result.success(123));
    when(() => mockProfileRepo.getUserProfile()).thenAnswer((_) async => null);
    when(() => mockAudio.start(onAudioChunk: any(named: 'onAudioChunk'))).thenAnswer((_) async {});
    when(() => mockClient.connect(
      modelName: any(named: 'modelName'),
      systemPrompt: any(named: 'systemPrompt'),
      voiceName: any(named: 'voiceName'),
    )).thenAnswer((_) {});

    final agent = container.read(voiceTutorAgentProvider.notifier);
    await agent.startSession();

    verify(() => mockClient.connect(
      modelName: any(named: 'modelName'),
      systemPrompt: any(named: 'systemPrompt'),
      voiceName: any(named: 'voiceName'),
    )).called(1);
  });

  test('long user speech: receiving multiple STT chunks does not end the speech or force a reconnect', () async {
    Function(String)? userTranscriptCallback;

    when(() => mockRepo.startNewSession()).thenAnswer((_) async => Result.success(123));
    when(() => mockProfileRepo.getUserProfile()).thenAnswer((_) async => null);
    when(() => mockAudio.start(onAudioChunk: any(named: 'onAudioChunk'))).thenAnswer((_) async {});
    when(() => mockClient.connect(
      modelName: any(named: 'modelName'),
      systemPrompt: any(named: 'systemPrompt'),
      voiceName: any(named: 'voiceName'),
    )).thenAnswer((_) {});
    when(() => mockClient.forceReconnect()).thenAnswer((_) {});

    when(() => mockClient.onUserTranscriptReceived = any()).thenAnswer((invocation) => 
        userTranscriptCallback = invocation.positionalArguments[0] as Function(String)?);

    final agent = container.read(voiceTutorAgentProvider.notifier);
    await agent.startSession();

    expect(userTranscriptCallback, isNotNull);

    // Simulate long continuous monologue stream over time
    userTranscriptCallback!(' When I was younger');
    userTranscriptCallback!(', I used to live in a small town');
    userTranscriptCallback!(' where everybody knew each other');
    userTranscriptCallback!(' and we played outside until dark.');

    final state = container.read(voiceTutorAgentProvider);
    expect(state.status, TutorState.listening);
    expect(state.messages.length, 1);
    expect(state.messages.first.text, 'When I was younger, I used to live in a small town where everybody knew each other and we played outside until dark.');

    // Crucially: the speech must not be ended nor the connection reset while transcripts arrive!
    verifyNever(() => mockClient.sendActivityEnd());
    verifyNever(() => mockClient.forceReconnect());
  });

  test('continuous speech in thinking state reverts to listening and opens the speech', () async {
    Function(List<int>)? audioChunkCallback;

    when(() => mockRepo.startNewSession()).thenAnswer((_) async => Result.success(123));
    when(() => mockProfileRepo.getUserProfile()).thenAnswer((_) async => null);
    when(() => mockAudio.isPlaying).thenReturn(false);
    when(() => mockAudio.start(onAudioChunk: any(named: 'onAudioChunk'))).thenAnswer((invocation) async {
      audioChunkCallback = invocation.namedArguments[const Symbol('onAudioChunk')] as Function(List<int>)?;
    });
    when(() => mockClient.connect(
      modelName: any(named: 'modelName'),
      systemPrompt: any(named: 'systemPrompt'),
      voiceName: any(named: 'voiceName'),
    )).thenAnswer((_) {});
    when(() => mockClient.sendAudioChunk(any())).thenAnswer((_) {});
    when(() => mockClient.sendText(any())).thenAnswer((_) {});

    final agent = container.read(voiceTutorAgentProvider.notifier);
    await agent.startSession();

    expect(audioChunkCallback, isNotNull);

    // Manually put into thinking state (as if waiting for tutor response)
    agent.sendText('Thinking test');
    expect(container.read(voiceTutorAgentProvider).status, TutorState.thinking);

    // User speaks again (100 ms blocks of audible 16-bit PCM) – 600 ms do not interrupt the tutor yet
    final audioBuffer = List<int>.filled(3200, 50);
    for (var i = 0; i < 6; i++) {
      audioChunkCallback!(audioBuffer);
    }
    expect(container.read(voiceTutorAgentProvider).status, TutorState.thinking);
    verifyNever(() => mockClient.sendAudioChunk(any()));

    audioChunkCallback!(audioBuffer);

    // After 700 ms the state reverts to listening, the speech opens and all blocks reach the server
    expect(container.read(voiceTutorAgentProvider).status, TutorState.listening);
    verify(() => mockClient.sendActivityStart()).called(1);
    verify(() => mockClient.sendAudioChunk(audioBuffer)).called(7);
  });

  test('ambient room noise does not trigger false speech detection or cancel silence timer', () async {
    Function(List<int>)? audioChunkCallback;

    when(() => mockRepo.startNewSession()).thenAnswer((_) async => Result.success(123));
    when(() => mockProfileRepo.getUserProfile()).thenAnswer((_) async => null);
    when(() => mockAudio.isPlaying).thenReturn(false);
    when(() => mockAudio.start(onAudioChunk: any(named: 'onAudioChunk'))).thenAnswer((invocation) async {
      audioChunkCallback = invocation.namedArguments[const Symbol('onAudioChunk')] as Function(List<int>)?;
    });
    when(() => mockClient.connect(
      modelName: any(named: 'modelName'),
      systemPrompt: any(named: 'systemPrompt'),
      voiceName: any(named: 'voiceName'),
    )).thenAnswer((_) {});
    when(() => mockClient.sendAudioChunk(any())).thenAnswer((_) {});
    when(() => mockClient.sendText(any())).thenAnswer((_) {});

    final agent = container.read(voiceTutorAgentProvider.notifier);
    await agent.startSession();

    expect(audioChunkCallback, isNotNull);

    // 1. Send 10 chunks of ambient room noise (RMS ~80, volume ~0.049, typical OnePlus noise floor)
    // 16-bit PCM little endian: byte[0]=80, byte[1]=0 -> sample = 80.
    final noiseChunk = List<int>.generate(640, (i) => i.isEven ? 80 : 0);
    for (int i = 0; i < 10; i++) {
      audioChunkCallback!(noiseChunk);
    }

    // Agent must stay in listening state without phantom speech detection
    expect(container.read(voiceTutorAgentProvider).status, TutorState.listening);
    verifyNever(() => mockClient.sendActivityStart());

    // 2. Put into thinking state - ambient noise must NOT revert thinking to listening
    agent.sendText('Thinking test');
    expect(container.read(voiceTutorAgentProvider).status, TutorState.thinking);

    for (int i = 0; i < 5; i++) {
      audioChunkCallback!(noiseChunk);
    }
    // Must remain in thinking state despite background noise
    expect(container.read(voiceTutorAgentProvider).status, TutorState.thinking);
    // ...and without speech no audio reaches the server at all
    verifyNever(() => mockClient.sendAudioChunk(noiseChunk));
  });

  group('tutor turns', () {
    void Function()? turnCompleteCallback;
    Function(String)? textCallback;

    setUp(() {
      turnCompleteCallback = null;
      textCallback = null;
      when(() => mockRepo.startNewSession()).thenAnswer((_) async => Result.success(123));
      when(() => mockProfileRepo.getUserProfile()).thenAnswer((_) async => null);
      when(() => mockAudio.start(onAudioChunk: any(named: 'onAudioChunk'))).thenAnswer((_) async {});
      when(() => mockAudio.isPlaying).thenReturn(false);
      when(() => mockClient.connect(
        modelName: any(named: 'modelName'),
        systemPrompt: any(named: 'systemPrompt'),
        voiceName: any(named: 'voiceName'),
        )).thenAnswer((_) {});
      when(() => mockClient.onTurnComplete = any()).thenAnswer((invocation) => turnCompleteCallback =
          (invocation.positionalArguments[0] as void Function()?) ?? turnCompleteCallback);
      when(() => mockClient.onTextReceived = any()).thenAnswer((invocation) => textCallback =
          (invocation.positionalArguments[0] as Function(String)?) ?? textCallback);
    });

    test('a finished tutor turn does not cancel the pause set by the student', () async {
      final agent = container.read(voiceTutorAgentProvider.notifier);
      await agent.startSession();

      textCallback!('Tell me more about the app.');
      await agent.pauseSession();
      expect(container.read(voiceTutorAgentProvider).status, TutorState.paused);

      turnCompleteCallback!();

      final state = container.read(voiceTutorAgentProvider);
      expect(state.status, TutorState.paused);
      expect(state.messages.last.text, 'Tell me more about the app.');
    });

    test('ending the call clears the chat so the call page shows the topic choice again', () async {
      // Po hovoru zůstával viset chat bez ovládání, výběr tématu vrátil jen restart aplikace
      final agent = container.read(voiceTutorAgentProvider.notifier);
      await agent.startSession();

      textCallback!('Tell me more about the app.');
      turnCompleteCallback!();
      expect(container.read(voiceTutorAgentProvider).messages, isNotEmpty);

      await agent.stopSession('test');

      final state = container.read(voiceTutorAgentProvider);
      expect(state.status, TutorState.idle);
      expect(state.messages, isEmpty);
    });

    test('leaving the app pauses the call and coming back keeps it paused', () async {
      // Na pozadí Android aplikaci bez služby na popředí ztlumí mikrofon
      final agent = container.read(voiceTutorAgentProvider.notifier);
      await agent.startSession();
      final before = container.read(voiceTutorAgentProvider).status;

      // Stažená lišta oznámení nebo systémový dialog hovor nepozastaví
      agent.didChangeAppLifecycleState(AppLifecycleState.inactive);
      await pumpEventQueue();
      expect(container.read(voiceTutorAgentProvider).status, before);

      agent.didChangeAppLifecycleState(AppLifecycleState.hidden);
      agent.didChangeAppLifecycleState(AppLifecycleState.paused);
      await pumpEventQueue();
      expect(container.read(voiceTutorAgentProvider).status, TutorState.paused);
      verify(() => mockAudio.stop()).called(1);

      agent.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await pumpEventQueue();
      expect(container.read(voiceTutorAgentProvider).status, TutorState.paused);
      verify(() => mockAudio.start(onAudioChunk: any(named: 'onAudioChunk'))).called(1);
      verifyNever(() => mockClient.forceReconnect());
    });

    test('a turn transcribed only as "..." is not added to the conversation', () async {
      final agent = container.read(voiceTutorAgentProvider.notifier);
      await agent.startSession();

      textCallback!('...');
      turnCompleteCallback!();

      final state = container.read(voiceTutorAgentProvider);
      expect(state.messages, isEmpty);
      expect(state.currentTranscript, isEmpty);
      verifyNever(() => mockRepo.addTranscript(
        sessionId: any(named: 'sessionId'),
        speaker: 'tutor',
        content: any(named: 'content'),
      ));
    });
  });

  // Lekce 48: student si odskočil do jiné aplikace nadiktovat zprávu. Android té naší asi po pěti
  // vteřinách odřízl síť, klient marně zkusil pět připojení a pozastavený hovor skončil chybou.
  group('a call left for another app', () {
    Function(String)? errorCallback;
    Function(bool)? connectionStatus;
    Function(String)? tutorText;
    void Function()? turnComplete;

    setUp(() {
      errorCallback = null;
      connectionStatus = null;
      tutorText = null;
      turnComplete = null;
      when(() => mockRepo.startNewSession()).thenAnswer((_) async => Result.success(123));
      when(() => mockProfileRepo.getUserProfile()).thenAnswer((_) async => null);
      when(() => mockAudio.isPlaying).thenReturn(false);
      when(() => mockAudio.start(onAudioChunk: any(named: 'onAudioChunk'))).thenAnswer((_) async {});
      when(() => mockClient.connect(
        modelName: any(named: 'modelName'),
        systemPrompt: any(named: 'systemPrompt'),
        voiceName: any(named: 'voiceName'),
      )).thenAnswer((_) {});
      when(() => mockClient.sendText(any())).thenAnswer((_) {});
      // Vynucené navázání klient ohlásí jako výpadek
      when(() => mockClient.forceReconnect()).thenAnswer((_) => connectionStatus!(false));
      // stopSession callbacky nuluje, proto si držíme ty poslední nenulové
      when(() => mockClient.onError = any()).thenAnswer((invocation) => errorCallback =
          (invocation.positionalArguments[0] as Function(String)?) ?? errorCallback);
      when(() => mockClient.onConnectionStatusChanged = any()).thenAnswer((invocation) => connectionStatus =
          (invocation.positionalArguments[0] as Function(bool)?) ?? connectionStatus);
      when(() => mockClient.onTextReceived = any()).thenAnswer((invocation) =>
          tutorText = (invocation.positionalArguments[0] as Function(String)?) ?? tutorText);
      when(() => mockClient.onTurnComplete = any()).thenAnswer((invocation) => turnComplete =
          (invocation.positionalArguments[0] as void Function()?) ?? turnComplete);
    });

    TutorState status() => container.read(voiceTutorAgentProvider).status;

    void leaveApp(VoiceTutorAgent agent) {
      agent.didChangeAppLifecycleState(AppLifecycleState.inactive);
      agent.didChangeAppLifecycleState(AppLifecycleState.hidden);
      agent.didChangeAppLifecycleState(AppLifecycleState.paused);
    }

    void comeBack(VoiceTutorAgent agent) {
      agent.didChangeAppLifecycleState(AppLifecycleState.hidden);
      agent.didChangeAppLifecycleState(AppLifecycleState.inactive);
      agent.didChangeAppLifecycleState(AppLifecycleState.resumed);
    }

    test('stays paused without the network and goes on after the return', () async {
      final agent = container.read(voiceTutorAgentProvider.notifier);
      await agent.startSession();
      tutorText!('Do you prefer crabs or penguins?');
      turnComplete!();

      leaveApp(agent);
      when(() => mockClient.isConnected).thenReturn(false);
      connectionStatus!(false);
      errorCallback!('Nepodařilo se obnovit spojení po 5 pokusech.');
      await pumpEventQueue();

      expect(status(), TutorState.paused);
      verifyNever(() => mockClient.disconnect());
      verifyNever(() => mockMemory.analyzeSession(any()));

      // Spojení se naváže hned po návratu, ne až po klepnutí na Pokračovat
      comeBack(agent);
      verify(() => mockClient.forceReconnect()).called(1);
      expect(status(), TutorState.paused);

      when(() => mockClient.isConnected).thenReturn(true);
      connectionStatus!(true);
      verify(() => mockClient.sendClientContent(
            role: 'user',
            text: any(named: 'text', that: contains('Do you prefer crabs or penguins?')),
            turnComplete: false,
          )).called(1);
      expect(status(), TutorState.paused);

      await agent.resumeSession();
      expect(status(), TutorState.listening);
      await agent.stopSession('test');
    });

    test('is closed and queued for the analysis, because Android may end the app any time', () async {
      final agent = container.read(voiceTutorAgentProvider.notifier);
      await agent.startSession();

      leaveApp(agent);
      await pumpEventQueue();
      verify(() => mockRepo.closeSession(123)).called(1);
      verify(() => mockMemory.analyzeLater(123)).called(1);

      // Hovor pokračoval: platí až jeho skutečný konec
      comeBack(agent);
      await agent.resumeSession();
      await agent.stopSession('test');
      verify(() => mockRepo.closeSession(123)).called(1);
      verify(() => mockMemory.analyzeSession(123)).called(1);
    });

    test('and ended after the return without going on lasts only until the student left', () async {
      final agent = container.read(voiceTutorAgentProvider.notifier);
      await agent.startSession();

      leaveApp(agent);
      verify(() => mockRepo.closeSession(123)).called(1);

      comeBack(agent);
      leaveApp(agent);
      comeBack(agent);
      await agent.stopSession('test');

      // Platí první odchod, čas strávený jinde se do délky lekce nepočítá
      verifyNever(() => mockRepo.closeSession(123));
      verify(() => mockMemory.analyzeSession(123)).called(1);
      expect(status(), TutorState.idle);
    });

    testWidgets('within its first second still gets the opening line', (tester) async {
      final agent = container.read(voiceTutorAgentProvider.notifier);
      await agent.startSession();
      leaveApp(agent);
      await tester.pump(const Duration(milliseconds: 1100));
      comeBack(agent);
      verifyNever(() => mockClient.sendText(any()));

      await agent.resumeSession();

      verify(() => mockClient.sendText(any())).called(1);
      await agent.stopSession('test');
    });

    test('an analysis that waits after a failed call runs again when the app is back', () async {
      final agent = container.read(voiceTutorAgentProvider.notifier);
      await agent.startSession();
      errorCallback!('Nepodařilo se obnovit spojení po 5 pokusech.');
      await pumpEventQueue();
      expect(status(), TutorState.error);
      verify(() => mockMemory.analyzeSession(123)).called(1);

      when(() => mockMemory.unfinishedAnalyses).thenReturn(const [123]);
      comeBack(agent);
      await pumpEventQueue();

      verify(() => mockMemory.analyzeSession(123)).called(1);
    });

    test('the topic offer is completed after the return, but not in the middle of a call', () async {
      // Lekce 48: na pozadí nebyla síť a místo zprávy zůstal v nabídce prázdný řádek
      final topics = _FakeTopicPreparation();
      container.dispose();
      container = ProviderContainer(overrides: [
        ...overrides,
        topicPreparationAgentProvider.overrideWith(() => topics),
      ]);
      final agent = container.read(voiceTutorAgentProvider.notifier);

      leaveApp(agent);
      comeBack(agent);
      expect(topics.prepareCalls, 1);

      await agent.startSession();
      leaveApp(agent);
      comeBack(agent);
      expect(topics.prepareCalls, 1);
      await agent.stopSession('test');
    });
  });

  test('stop while the session is being created in DB cancels the start and closes the new session', () async {
    final sessionCreated = Completer<Result<int>>();
    when(() => mockRepo.startNewSession()).thenAnswer((_) => sessionCreated.future);

    final agent = container.read(voiceTutorAgentProvider.notifier);
    final start = agent.startSession();

    await agent.stopSession('test');
    sessionCreated.complete(Result.success(123));
    await start;

    expect(container.read(voiceTutorAgentProvider).status, TutorState.idle);
    verify(() => mockRepo.closeSession(123)).called(1);
    verifyNever(() => mockClient.connect(
      modelName: any(named: 'modelName'),
      systemPrompt: any(named: 'systemPrompt'),
      voiceName: any(named: 'voiceName'),
    ));
  });

  test('stop while the profile is loading does not leave a call running without a DB session', () async {
    final profileLoaded = Completer<UserProfile?>();
    when(() => mockRepo.startNewSession()).thenAnswer((_) async => Result.success(123));
    when(() => mockProfileRepo.getUserProfile()).thenAnswer((_) => profileLoaded.future);

    final agent = container.read(voiceTutorAgentProvider.notifier);
    final start = agent.startSession();
    await Future<void>.delayed(Duration.zero);

    await agent.stopSession('test');
    profileLoaded.complete(null);
    await start;

    expect(container.read(voiceTutorAgentProvider).status, TutorState.idle);
    verify(() => mockRepo.closeSession(123)).called(1);
    verify(() => mockMemory.analyzeSession(123)).called(1);
    verifyNever(() => mockClient.connect(
      modelName: any(named: 'modelName'),
      systemPrompt: any(named: 'systemPrompt'),
      voiceName: any(named: 'voiceName'),
    ));
  });

  test('an analysis that failed without network runs again when the app is back', () async {
    when(() => mockMemory.unfinishedAnalyses).thenReturn(const [7]);
    final agent = container.read(voiceTutorAgentProvider.notifier);

    agent.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    verify(() => mockMemory.analyzeSession(7)).called(1);
  });

  test('connection error closes the session and starts the analysis, error stays visible', () async {
    Function(String)? errorCallback;

    when(() => mockRepo.startNewSession()).thenAnswer((_) async => Result.success(123));
    when(() => mockProfileRepo.getUserProfile()).thenAnswer((_) async => null);
    when(() => mockAudio.start(onAudioChunk: any(named: 'onAudioChunk'))).thenAnswer((_) async {});
    when(() => mockClient.connect(
      modelName: any(named: 'modelName'),
      systemPrompt: any(named: 'systemPrompt'),
      voiceName: any(named: 'voiceName'),
    )).thenAnswer((_) {});
    // stopSession callbacky nuluje, proto si držíme ten poslední nenulový
    when(() => mockClient.onError = any()).thenAnswer((invocation) => errorCallback =
        (invocation.positionalArguments[0] as Function(String)?) ?? errorCallback);

    final agent = container.read(voiceTutorAgentProvider.notifier);
    await agent.startSession();

    expect(errorCallback, isNotNull);
    errorCallback!('Nepodařilo se obnovit spojení po 5 pokusech.');
    await Future<void>.delayed(const Duration(milliseconds: 10));

    verify(() => mockRepo.closeSession(123)).called(1);
    verify(() => mockMemory.analyzeSession(123)).called(1);
    final state = container.read(voiceTutorAgentProvider);
    expect(state.status, TutorState.error);
    expect(state.errorMessage, 'Nepodařilo se obnovit spojení po 5 pokusech.');
  });

  test('start during an unfinished stop waits for it and keeps saving into the new session', () async {
    final audioStopped = Completer<void>();
    var audioStopCalls = 0;
    var nextSessionId = 123;

    when(() => mockRepo.startNewSession()).thenAnswer((_) async => Result.success(nextSessionId++));
    when(() => mockProfileRepo.getUserProfile()).thenAnswer((_) async => null);
    when(() => mockAudio.start(onAudioChunk: any(named: 'onAudioChunk'))).thenAnswer((_) async {});
    when(() => mockAudio.stop()).thenAnswer((_) => audioStopCalls++ == 0 ? audioStopped.future : Future.value());
    when(() => mockClient.connect(
      modelName: any(named: 'modelName'),
      systemPrompt: any(named: 'systemPrompt'),
      voiceName: any(named: 'voiceName'),
    )).thenAnswer((_) {});
    when(() => mockClient.sendText(any())).thenAnswer((_) {});

    final agent = container.read(voiceTutorAgentProvider.notifier);
    await agent.startSession();

    final stop = agent.stopSession('test');
    final restart = agent.startSession();
    audioStopped.complete();
    await stop;
    await restart;

    verify(() => mockRepo.closeSession(123)).called(1);
    expect(container.read(voiceTutorAgentProvider).status, TutorState.listening);

    agent.sendText('Hello');
    verify(() => mockRepo.addTranscript(sessionId: 124, speaker: 'user', content: 'Hello')).called(1);
  });

  test('an analysis that failed without network runs again after the app starts and the API key loads', () async {
    // Seznam lekcí čekajících na síť přežije ukončení aplikace (MemoryManagerAgent)
    when(() => mockStorage.read(key: any(named: 'key'))).thenAnswer((_) async => 'test-key');
    when(() => mockMemory.unfinishedAnalyses).thenReturn(const [7]);

    container.read(voiceTutorAgentProvider);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    verify(() => mockMemory.analyzeSession(7)).called(1);
  });

  group('opening line of the tutor', () {
    void Function()? setupCompleteCallback;

    setUp(() {
      setupCompleteCallback = null;
      when(() => mockRepo.startNewSession()).thenAnswer((_) async => Result.success(123));
      when(() => mockProfileRepo.getUserProfile()).thenAnswer((_) async => null);
      when(() => mockAudio.start(onAudioChunk: any(named: 'onAudioChunk'))).thenAnswer((_) async {});
      when(() => mockClient.connect(
        modelName: any(named: 'modelName'),
        systemPrompt: any(named: 'systemPrompt'),
        voiceName: any(named: 'voiceName'),
      )).thenAnswer((_) {});
      // stopSession callbacky nuluje, proto si držíme ten poslední nenulový
      when(() => mockClient.onSetupComplete = any()).thenAnswer((invocation) => setupCompleteCallback =
          (invocation.positionalArguments[0] as void Function()?) ?? setupCompleteCallback);
    });

    testWidgets('on a slow connection the opener goes out once the connection is ready', (tester) async {
      // Spojení se do vteřiny po zapnutí mikrofonu nestihlo připravit
      when(() => mockClient.isConnected).thenReturn(false);
      final agent = container.read(voiceTutorAgentProvider.notifier);
      await agent.startSession();

      await tester.pump(const Duration(milliseconds: 1100));
      verifyNever(() => mockClient.sendText(any()));
      expect(container.read(voiceTutorAgentProvider).status, TutorState.listening);

      // Server potvrdil nastavení: úvod, který čekal, se pošle teď (dřív se neposlal vůbec)
      when(() => mockClient.isConnected).thenReturn(true);
      setupCompleteCallback!();

      verify(() => mockClient.sendText(any())).called(1);
      expect(container.read(voiceTutorAgentProvider).status, TutorState.thinking);

      // Další potvrzení (obnovené spojení) už úvod neopakuje
      setupCompleteCallback!();
      verifyNever(() => mockClient.sendText(any()));

      await agent.stopSession('test');
    });

    testWidgets('a connection ready within the first second does not send the opener early', (tester) async {
      final agent = container.read(voiceTutorAgentProvider.notifier);
      await agent.startSession();

      // Student má vteřinu na to, aby začal sám
      setupCompleteCallback!();
      verifyNever(() => mockClient.sendText(any()));

      await tester.pump(const Duration(milliseconds: 1100));
      verify(() => mockClient.sendText(any())).called(1);

      await agent.stopSession('test');
    });

    testWidgets('the timer of a lesson that ended does not send the opener of the next lesson early', (tester) async {
      final agent = container.read(voiceTutorAgentProvider.notifier);
      await agent.startSession();
      await tester.pump(const Duration(milliseconds: 600));
      await agent.stopSession('test');

      // Druhá lekce začíná 0,6 s po první
      await agent.startSession();
      await tester.pump(const Duration(milliseconds: 500));
      // Časovač první lekce už doběhl, druhá má vteřinu teprve před sebou
      verifyNever(() => mockClient.sendText(any()));

      await tester.pump(const Duration(milliseconds: 600));
      verify(() => mockClient.sendText(any())).called(1);

      await agent.stopSession('test');
    });
  });

  group('a start that fails', () {
    setUp(() {
      when(() => mockRepo.startNewSession()).thenAnswer((_) async => Result.success(123));
      when(() => mockProfileRepo.getUserProfile()).thenAnswer((_) async => null);
      when(() => mockAudio.start(onAudioChunk: any(named: 'onAudioChunk'))).thenAnswer((_) async {});
      when(() => mockClient.connect(
        modelName: any(named: 'modelName'),
        systemPrompt: any(named: 'systemPrompt'),
        voiceName: any(named: 'voiceName'),
      )).thenAnswer((_) {});
    });

    test('without an API key the display is not kept on', () async {
      final noKey = ProviderContainer(
        overrides: [geminiLiveClientProvider.overrideWithValue(null), ...overrides.skip(1)],
      );
      addTearDown(noKey.dispose);

      await noKey.read(voiceTutorAgentProvider.notifier).startSession();

      final state = noKey.read(voiceTutorAgentProvider);
      expect(state.status, TutorState.error);
      expect(state.errorMessage, contains('Chybí API klíč'));
      verifyNever(() => mockWakelock.enable());
      verifyNever(() => mockRepo.startNewSession());
    });

    test('when the lesson cannot be created, the display is released and the real reason is shown', () async {
      when(() => mockRepo.startNewSession()).thenAnswer(
          (_) async => const Result<int>.failure(DatabaseFailure('Nepodařilo se založit novou lekci.')));

      final agent = container.read(voiceTutorAgentProvider.notifier);
      await agent.startSession();

      final state = container.read(voiceTutorAgentProvider);
      expect(state.status, TutorState.error);
      // Dřív „Neočekávaná chyba při startu: Failure(message: …)“
      expect(state.errorMessage, 'Nepodařilo se založit novou lekci.');
      verify(() => mockWakelock.enable()).called(1);
      verify(() => mockWakelock.disable()).called(1);
      verifyNever(() => mockClient.connect(
        modelName: any(named: 'modelName'),
        systemPrompt: any(named: 'systemPrompt'),
        voiceName: any(named: 'voiceName'),
      ));
    });

    test('a microphone failure closes the lesson, hangs up and releases the display', () async {
      when(() => mockAudio.start(onAudioChunk: any(named: 'onAudioChunk'))).thenThrow(Exception('no microphone'));

      final agent = container.read(voiceTutorAgentProvider.notifier)..selectScenario(7, 'Act as a shop assistant');
      await agent.startSession();

      final state = container.read(voiceTutorAgentProvider);
      expect(state.status, TutorState.error);
      expect(state.errorMessage, contains('Chyba mikrofonu'));
      expect(state.errorMessage, contains('no microphone'));
      // Dřív zůstala lekce v databázi otevřená do příštího startu a displej svítil dál
      verify(() => mockRepo.closeSession(123)).called(1);
      verify(() => mockClient.disconnect()).called(1);
      verify(() => mockWakelock.enable()).called(1);
      verify(() => mockWakelock.disable()).called(1);
      // Scénář zůstane v nabídce, dřív z ní zmizel i bez hovoru
      verifyNever(() => mockScenarioRepo.markScenarioUsed(any()));

      // Další start už nemá co dozavírat
      when(() => mockAudio.start(onAudioChunk: any(named: 'onAudioChunk'))).thenAnswer((_) async {});
      when(() => mockRepo.startNewSession()).thenAnswer((_) async => Result.success(124));
      await agent.startSession();
      expect(container.read(voiceTutorAgentProvider).status, TutorState.listening);
      verifyNever(() => mockRepo.closeSession(123));

      await agent.stopSession('test');
    });

    test('an unexpected error after the lesson was created closes it too', () async {
      when(() => mockProfileRepo.getUserProfile()).thenThrow(StateError('profile is broken'));

      final agent = container.read(voiceTutorAgentProvider.notifier);
      await agent.startSession();

      final state = container.read(voiceTutorAgentProvider);
      expect(state.status, TutorState.error);
      expect(state.errorMessage, contains('Neočekávaná chyba při startu'));
      verify(() => mockRepo.closeSession(123)).called(1);
      verify(() => mockWakelock.disable()).called(1);
    });
  });

  group('manual speech activity and corrected transcript', () {
    // Bloky po 100 ms (PCM 16-bit, 16 kHz): dva hlasité bloky jsou 200 ms řeči
    final loud = List<int>.filled(3200, 50);
    final quiet = List<int>.filled(3200, 0);
    final noise = List<int>.generate(640, (i) => i.isEven ? 80 : 0);

    late Function(List<int>) mic;
    Function(String)? userTranscript;
    Function(String)? tutorText;
    Function(bool)? connectionStatus;
    void Function()? turnComplete;
    void Function()? silencedTurnComplete;
    void Function()? activityEndUnconfirmed;

    setUp(() {
      turnComplete = null;
      silencedTurnComplete = null;
      userTranscript = null;
      tutorText = null;
      connectionStatus = null;
      activityEndUnconfirmed = null;
      when(() => mockRepo.startNewSession()).thenAnswer((_) async => Result.success(123));
      when(() => mockProfileRepo.getUserProfile()).thenAnswer((_) async => null);
      when(() => mockAudio.isPlaying).thenReturn(false);
      when(() => mockAudio.start(onAudioChunk: any(named: 'onAudioChunk'))).thenAnswer((invocation) async {
        mic = invocation.namedArguments[const Symbol('onAudioChunk')] as Function(List<int>);
      });
      when(() => mockClient.connect(
        modelName: any(named: 'modelName'),
        systemPrompt: any(named: 'systemPrompt'),
        voiceName: any(named: 'voiceName'),
      )).thenAnswer((_) {});
      when(() => mockClient.sendText(any())).thenAnswer((_) {});
      when(() => mockClient.forceReconnect()).thenAnswer((_) {});
      // stopSession callbacky nuluje, proto si držíme ty poslední nenulové
      when(() => mockClient.onUserTranscriptReceived = any()).thenAnswer((invocation) => userTranscript =
          (invocation.positionalArguments[0] as Function(String)?) ?? userTranscript);
      when(() => mockClient.onTextReceived = any()).thenAnswer((invocation) =>
          tutorText = (invocation.positionalArguments[0] as Function(String)?) ?? tutorText);
      when(() => mockClient.onConnectionStatusChanged = any()).thenAnswer((invocation) => connectionStatus =
          (invocation.positionalArguments[0] as Function(bool)?) ?? connectionStatus);
      when(() => mockClient.onTurnComplete = any()).thenAnswer((invocation) => turnComplete =
          (invocation.positionalArguments[0] as void Function()?) ?? turnComplete);
      when(() => mockClient.onSilencedTurnComplete = any()).thenAnswer((invocation) => silencedTurnComplete =
          (invocation.positionalArguments[0] as void Function()?) ?? silencedTurnComplete);
      when(() => mockClient.onActivityEndUnconfirmed = any()).thenAnswer((invocation) =>
          activityEndUnconfirmed =
              (invocation.positionalArguments[0] as void Function()?) ?? activityEndUnconfirmed);
    });

    /// Student mluví [blocks] × 100 ms. Od 0,7 s je to jistě řeč a hned se posílá serveru.
    void speak([int blocks = 7]) {
      for (var i = 0; i < blocks; i++) {
        mic(loud);
      }
    }

    /// Student řekne větu a odmlčí se, takže se po tichu ohlásí konec řeči.
    Future<void> speakAndPause(WidgetTester tester) async {
      mic(noise);
      speak();
      mic(quiet);
      await tester.pump(const Duration(milliseconds: 2100));
      await tester.pump();
    }

    testWidgets('speech opens the activity with the pre-roll and silence ends it', (tester) async {
      final agent = container.read(voiceTutorAgentProvider.notifier);
      await agent.startSession();

      mic(noise);
      speak(6);
      // 0,6 s hlasu: replika se zatím jen nahrává
      verifyNever(() => mockClient.sendActivityStart());
      mic(loud);
      verifyInOrder([
        () => mockClient.sendActivityStart(),
        () => mockClient.sendAudioChunk(noise),
      ]);
      verify(() => mockClient.sendAudioChunk(loud)).called(7);

      mic(quiet);
      await tester.pump(const Duration(milliseconds: 1900));
      verifyNever(() => mockClient.sendActivityEnd());
      await tester.pump(const Duration(milliseconds: 200));
      verify(() => mockClient.sendActivityEnd()).called(1);
      expect(container.read(voiceTutorAgentProvider).status, TutorState.thinking);

      await agent.stopSession('test');
    });

    testWidgets('a scenario is used up only by a call in which the student said something', (tester) async {
      final agent = container.read(voiceTutorAgentProvider.notifier);

      // Student zavěsí, než něco řekne
      agent.selectScenario(7, 'Act as a shop assistant');
      await agent.startSession();
      tutorText!('Hello, how can I help you?');
      turnComplete!();
      await agent.stopSession('test');
      verifyNever(() => mockScenarioRepo.markScenarioUsed(any()));

      agent.selectScenario(7, 'Act as a shop assistant');
      await agent.startSession();
      await speakAndPause(tester);
      userTranscript!('I want to return these shoes.');
      verifyNever(() => mockScenarioRepo.markScenarioUsed(any()));
      await agent.stopSession('test');
      // Až pak začne rozbor, po kterém se plánují nové scénáře
      verifyInOrder([
        () => mockScenarioRepo.markScenarioUsed(7),
        () => mockMemory.analyzeSession(123),
      ]);

      // Volný pokec má místo čísla scénáře zápornou značku
      agent.selectScenario(-1, '__free_talk__');
      await agent.startSession();
      await speakAndPause(tester);
      userTranscript!('I had a busy day.');
      await agent.stopSession('test');
      verifyNever(() => mockScenarioRepo.markScenarioUsed(any()));
    });

    testWidgets('a radio playing from the start of the call does not silence the opening line', (tester) async {
      // Lekce 44: rádio otevřelo řeč studenta dřív, než se úvod poslal, a tutor celou lekci mlčel
      final radio = List<int>.generate(3200, (i) => i.isEven ? 210 : 0); // hlasitost 0,08
      final agent = container.read(voiceTutorAgentProvider.notifier);
      await agent.startSession();

      for (var i = 0; i < 30; i++) {
        mic(radio);
        await tester.pump(const Duration(milliseconds: 100));
      }

      verify(() => mockClient.sendText(any())).called(1);
      verifyNever(() => mockClient.sendActivityStart());
      expect(container.read(voiceTutorAgentProvider).status, TutorState.thinking);

      await agent.stopSession('test');
    });

    testWidgets('a quieter radio neither holds the end of speech nor counts as another reply', (tester) async {
      // Dřív se čekalo na ticho, které s puštěným rádiem nepřišlo, a tutor se nedostal ke slovu
      final radio = List<int>.filled(3200, 3);
      Future<void> playRadio(int blocks) async {
        for (var i = 0; i < blocks; i++) {
          mic(radio);
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      final agent = container.read(voiceTutorAgentProvider.notifier);
      await agent.startSession();

      speak(20);
      await playRadio(45);
      verify(() => mockClient.sendActivityStart()).called(1);
      verify(() => mockClient.sendActivityEnd()).called(1);

      await playRadio(60);
      verifyNever(() => mockClient.sendActivityStart());

      speak(10);
      await tester.pump();
      verify(() => mockClient.sendActivityStart()).called(1);

      await agent.stopSession('test');
    });

    testWidgets('the lesson metrics measure the reply time from the end of speech and count the saved reply',
        (tester) async {
      when(() => mockTranscriber.transcribe(any(), previousTutorLine: any(named: 'previousTutorLine')))
          .thenAnswer((_) async => 'I work on a new video for my app.');
      final agent = container.read(voiceTutorAgentProvider.notifier);
      await agent.startSession();

      mic(noise);
      speak();
      // Ticho na konci se nahrává taky, celá nahrávka má přes 3 s (jako skoro každá replika)
      for (var i = 0; i < 25; i++) {
        mic(quiet);
      }
      await tester.pump(const Duration(milliseconds: 2100));
      await tester.pump();
      verify(() => mockClient.sendActivityEnd()).called(1);

      // Tutor ještě neodpověděl a konec řeči už je zapsaný. Dřív se zapsal až s odpovědí,
      // takže reakční doba vycházela na 0–2 ms (lekce 27).
      expect(agent.metrics.isAwaitingResponse, isTrue);
      expect(agent.metrics.userReplies, 0);

      userTranscript!('I work on new video');
      tutorText!('That sounds great!');
      await tester.pump();

      // Dřív se nahrávky od 3 s nepočítaly a souhrn lekce hlásil „user: 0“
      expect(agent.metrics.userReplies, 1);

      await agent.stopSession('test');
    });

    testWidgets('three short replies trigger frustration recalibration even when trailing silence exceeds 3 s',
        (tester) async {
      final sentContent = <String>[];
      when(() => mockClient.sendClientContent(
            role: any(named: 'role'),
            text: any(named: 'text'),
            turnComplete: any(named: 'turnComplete'),
          )).thenAnswer((invocation) => sentContent.add(invocation.namedArguments[#text] as String));

      final agent = container.read(voiceTutorAgentProvider.notifier);
      await agent.startSession();

      final tutorReplies = ['Are you busy?', 'What did you do?', 'Do you like it?'];
      final studentReplies = ['Yes.', 'Nothing.', 'Maybe.'];

      for (var i = 0; i < 3; i++) {
        mic(noise);
        speak(); // 700 ms hlasu (< 3 s řeči)
        for (var q = 0; q < 25; q++) {
          mic(quiet); // + 2,5 s ticha -> audioMs >= 3000, ale voicedMs == 700
        }
        await tester.pump(const Duration(milliseconds: 2100));
        await tester.pump();
        userTranscript!(studentReplies[i]);
        tutorText!(tutorReplies[i]);
        turnComplete!();
        await tester.pump();
      }

      expect(agent.metrics.frustrationDetections, 1);
      expect(sentContent.where((t) => t.contains(LiveTutorPrompts.frustrationRecalibration)), hasLength(1));

      await agent.stopSession('test');
    });

    testWidgets('buttons tapped while the lesson is ending do not restart the microphone or the connection',
        (tester) async {
      // Lekce 28: opravný přepis poslední repliky nedobíhal, ukončení trvalo 8 s a hovor
      // vypadal jako běžící. Student klepl na Pauzu a Pokračovat: mikrofon se zapnul znovu,
      // spojení se navázalo znovu a obojí zůstalo po konci lekce viset.
      final correction = Completer<String?>();
      when(() => mockTranscriber.transcribe(any(), previousTutorLine: any(named: 'previousTutorLine')))
          .thenAnswer((_) => correction.future);
      final agent = container.read(voiceTutorAgentProvider.notifier);
      await agent.startSession();
      await speakAndPause(tester);
      userTranscript!('I must go.');

      final stop = agent.stopSession('test');
      await tester.pump(const Duration(seconds: 1));
      // Na displeji je vidět, že se lekce ukončuje
      expect(container.read(voiceTutorAgentProvider).status, TutorState.ending);
      when(() => mockClient.isConnected).thenReturn(false);

      await agent.pauseSession();
      await agent.resumeSession();
      agent.sendText('Hello?');
      agent.forceTopicChange();
      agent.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await tester.pump();

      expect(container.read(voiceTutorAgentProvider).status, TutorState.ending);
      // Mikrofon se zapnul jen jednou, na začátku lekce
      verify(() => mockAudio.start(onAudioChunk: any(named: 'onAudioChunk'))).called(1);
      verifyNever(() => mockClient.forceReconnect());
      verifyNever(() => mockClient.sendText('Hello?'));

      await tester.pump(const Duration(seconds: 8));
      await stop;
      expect(container.read(voiceTutorAgentProvider).status, TutorState.idle);

      // Opravný přepis doběhne až po konci lekce. Bublina by zakryla výběr dalšího hovoru.
      correction.complete('I must go.');
      await tester.pump();
      expect(container.read(voiceTutorAgentProvider).messages, isEmpty);
    });

    testWidgets('a short reply goes to Tudor only after the check finds speech', (tester) async {
      when(() => mockTranscriber.transcribe(any(), previousTutorLine: any(named: 'previousTutorLine')))
          .thenAnswer((_) async => 'Yes.');
      final agent = container.read(voiceTutorAgentProvider.notifier);
      await agent.startSession();

      speak(3); // „Yes.“: 0,3 s hlasu
      mic(quiet);
      verifyNever(() => mockClient.sendActivityStart());

      await tester.pump(const Duration(milliseconds: 2100));
      await tester.pump();
      verifyInOrder([
        () => mockClient.sendActivityStart(),
        () => mockClient.sendAudioChunk(loud),
        () => mockClient.sendActivityEnd(),
      ]);
      expect(container.read(voiceTutorAgentProvider).status, TutorState.thinking);
      // Ověření poslouží jako opravný přepis, druhý požadavek se neposílá
      verify(() => mockTranscriber.transcribe(any(), previousTutorLine: any(named: 'previousTutorLine')))
          .called(1);

      await agent.stopSession('test');
    });

    testWidgets('a short sound transcribed as a whole sentence is noise, checked without the tutor line',
        (tester) async {
      // 9. 11.: z 240 ms hlasu ženy telefonující vedle vznikla věta podle otázky tutora
      when(() => mockTranscriber.transcribe(any(), previousTutorLine: any(named: 'previousTutorLine')))
          .thenAnswer((_) async => 'Eh, so, they were changing at the same time?');
      final agent = container.read(voiceTutorAgentProvider.notifier);
      await agent.startSession();
      await tester.pump(const Duration(seconds: 1)); // úvodní replika tutora
      clearInteractions(mockClient);

      speak(2);
      mic(quiet);
      await tester.pump(const Duration(milliseconds: 2100));
      await tester.pump();

      verifyNever(() => mockClient.sendActivityStart());
      verify(() => mockTranscriber.transcribe(any(), previousTutorLine: null)).called(1);
      expect(container.read(voiceTutorAgentProvider).messages.where((m) => m.isUser), isEmpty);

      await agent.stopSession('test');
    });

    testWidgets('a short sound without speech never reaches Tudor', (tester) async {
      when(() => mockTranscriber.transcribe(any(), previousTutorLine: any(named: 'previousTutorLine')))
          .thenAnswer((_) async => '');
      final agent = container.read(voiceTutorAgentProvider.notifier);
      await agent.startSession();
      await tester.pump(const Duration(seconds: 1)); // úvodní replika tutora
      clearInteractions(mockClient);

      speak(3); // „hm“, zakašlání nebo ruch
      mic(quiet);
      await tester.pump(const Duration(milliseconds: 2100));
      await tester.pump();

      verifyNever(() => mockClient.sendActivityStart());
      verifyNever(() => mockClient.sendActivityEnd());
      verifyNever(() => mockClient.sendAudioChunk(any()));
      expect(container.read(voiceTutorAgentProvider).messages.where((m) => m.isUser), isEmpty);

      await agent.stopSession('test');
    });

    testWidgets('a sound at the very start does not swallow the tutor opening line', (tester) async {
      when(() => mockTranscriber.transcribe(any(), previousTutorLine: any(named: 'previousTutorLine')))
          .thenAnswer((_) async => '');
      final agent = container.read(voiceTutorAgentProvider.notifier);
      await agent.startSession();

      speak(3);
      mic(quiet);
      await tester.pump(const Duration(seconds: 1));
      // Replika se ještě ověřuje, úvod tutora čeká
      verifyNever(() => mockClient.sendText(any()));

      await tester.pump(const Duration(milliseconds: 1100));
      await tester.pump();
      verify(() => mockClient.sendText(any())).called(1);

      await agent.stopSession('test');
    });

    testWidgets('a short sound does not open the speech', (tester) async {
      final agent = container.read(voiceTutorAgentProvider.notifier);
      await agent.startSession();

      // Klepnutí nebo nádech: 100 ms nad prahem řeči a zase ticho
      mic(loud);
      mic(quiet);
      mic(loud);
      mic(quiet);
      await tester.pump(const Duration(seconds: 3));

      verifyNever(() => mockClient.sendActivityStart());
      verifyNever(() => mockClient.sendAudioChunk(any()));

      await agent.stopSession('test');
    });

    testWidgets('a recording without speech never shows the live "¿Qué?" and saves nothing', (tester) async {
      final correction = Completer<String?>();
      when(() => mockTranscriber.transcribe(any(), previousTutorLine: any(named: 'previousTutorLine')))
          .thenAnswer((_) => correction.future);
      final agent = container.read(voiceTutorAgentProvider.notifier);
      await agent.startSession();

      await speakAndPause(tester);
      // Dřív se ukázal a za tři vteřiny zase zmizel (lekce 47: „sujeito“)
      userTranscript!('¿Qué?');
      expect(container.read(voiceTutorAgentProvider).messages, isEmpty);

      correction.complete(''); // opravný přepis: v nahrávce není řeč
      await tester.pump();
      tutorText!('Sorry, could you say that again?');
      await tester.pump();

      final messages = container.read(voiceTutorAgentProvider).messages;
      expect(messages.where((m) => m.isUser), isEmpty);
      verifyNever(() => mockRepo.addTranscript(
        sessionId: any(named: 'sessionId'),
        speaker: 'user',
        content: any(named: 'content'),
        timestamp: any(named: 'timestamp'),
      ));

      await agent.stopSession('test');
    });

    testWidgets('the configured patience decides how long the silence must be', (tester) async {
      when(() => mockPrefs.getInt(any())).thenReturn(800); // „Rychlá“ trpělivost
      final agent = container.read(voiceTutorAgentProvider.notifier);
      await agent.startSession();

      speak();
      mic(quiet);
      await tester.pump(const Duration(milliseconds: 1200));
      verifyNever(() => mockClient.sendActivityEnd());
      await tester.pump(const Duration(milliseconds: 200));
      verify(() => mockClient.sendActivityEnd()).called(1);

      await agent.stopSession('test');
    });

    testWidgets('a tutor turn ending while the student speaks does not keep the speech open', (tester) async {
      final agent = container.read(voiceTutorAgentProvider.notifier);
      await agent.startSession();
      speak();

      // Přerušená odpověď tutora skončí, zatímco student mluví
      turnComplete!();
      mic(quiet);
      await tester.pump(const Duration(milliseconds: 2100));
      verify(() => mockClient.sendActivityEnd()).called(1);

      await agent.stopSession('test');
    });

    testWidgets('the end of a silenced tutor turn keeps the speech the student has started', (tester) async {
      final agent = container.read(voiceTutorAgentProvider.notifier);
      await agent.startSession();
      tutorText!('Well, let me tell you a long story');
      agent.injectMidSessionGuidance('Ask about the garden.');

      // Student tutora ztišil a mluví 0,3 s, takže serveru se ještě nic neposlalo
      agent.interruptPlayback();
      speak(3);
      silencedTurnComplete!();
      // Pokyn, který čekal na konec tahu, odejde
      verify(() => mockClient.sendClientContent(
            role: 'user',
            text: any(named: 'text', that: contains('Ask about the garden.')),
            turnComplete: false,
          )).called(1);

      speak(4);
      verify(() => mockClient.sendActivityStart()).called(1);
      verify(() => mockClient.sendAudioChunk(loud)).called(7);
      expect(container.read(voiceTutorAgentProvider).status, TutorState.listening);

      mic(quiet);
      await tester.pump(const Duration(milliseconds: 2100));
      verify(() => mockClient.sendActivityEnd()).called(1);

      await agent.stopSession('test');
    });

    testWidgets('pause keeps the student speech open and silence after resume ends it', (tester) async {
      final agent = container.read(voiceTutorAgentProvider.notifier);
      await agent.startSession();
      speak();
      verify(() => mockClient.sendActivityStart()).called(1);

      await agent.pauseSession();
      await tester.pump(const Duration(seconds: 5));
      verifyNever(() => mockClient.sendActivityEnd());

      await agent.resumeSession();
      mic(quiet);
      await tester.pump(const Duration(milliseconds: 2100));
      verify(() => mockClient.sendActivityEnd()).called(1);
      // Po obnovení pokračovala tatáž řeč
      verifyNever(() => mockClient.sendActivityStart());

      await agent.stopSession('test');
    });

    testWidgets('a pause in a reply continued after a break does not lose its beginning', (tester) async {
      final agent = container.read(voiceTutorAgentProvider.notifier);
      await agent.startSession();
      await speakAndPause(tester);
      userTranscript!('I was in Brno with my friends.');

      // Tutor ještě neodpověděl a student mluví dál. Pauza dřív repliku uzavřela, další
      // přepis její začátek přepsal a z bubliny i z lekce zmizel.
      speak();
      await agent.pauseSession();
      await tester.pump(const Duration(seconds: 5));
      await agent.resumeSession();
      mic(quiet);
      await tester.pump(const Duration(milliseconds: 2100));
      userTranscript!('And we watched a movie.');
      tutorText!('Sounds great!');
      await tester.pump();

      const whole = 'I was in Brno with my friends. And we watched a movie.';
      final messages = container.read(voiceTutorAgentProvider).messages;
      expect([for (final m in messages) if (m.isUser) m.text], [whole]);
      verify(() => mockRepo.addTranscript(
            sessionId: 123,
            speaker: 'user',
            content: whole,
            timestamp: any(named: 'timestamp'),
          )).called(1);

      await agent.stopSession('test');
    });

    testWidgets('a connection closed during a long pause gets the conversation context back', (tester) async {
      final agent = container.read(voiceTutorAgentProvider.notifier);
      await agent.startSession();
      await speakAndPause(tester);
      userTranscript!('I saw the new Avatar movie.');
      tutorText!('Nice! What did you like about it?');
      turnComplete!();
      await tester.pump();
      await agent.pauseSession();

      // 9. 11.: po dvou minutách pauzy server spojení zavřel (1008) a klient ho navázal znovu
      connectionStatus!(false);
      connectionStatus!(true);
      verify(() => mockClient.sendClientContent(
            role: 'user',
            text: any(named: 'text', that: contains('What did you like about it?')),
            turnComplete: false,
          )).called(1);
      expect(container.read(voiceTutorAgentProvider).status, TutorState.paused);

      await tester.pump(const Duration(seconds: 1));
      await agent.stopSession('test');
    });

    testWidgets('pause and an immediate resume end listening, the mic starts only after it stopped',
        (tester) async {
      final agent = container.read(voiceTutorAgentProvider.notifier);
      await agent.startSession();
      // Vypnutí mikrofonu chvíli trvá
      final stopped = Completer<void>();
      final steps = <String>[];
      when(() => mockAudio.stop()).thenAnswer((_) {
        steps.add('stop');
        return stopped.future;
      });
      when(() => mockAudio.start(onAudioChunk: any(named: 'onAudioChunk'))).thenAnswer((invocation) async {
        steps.add('start');
        mic = invocation.namedArguments[const Symbol('onAudioChunk')] as Function(List<int>);
      });

      final pause = agent.pauseSession();
      expect(container.read(voiceTutorAgentProvider).status, TutorState.paused);
      // Druhé klepnutí hned po prvním: obnovení, ne další pauza
      final resume = agent.resumeSession();
      expect(container.read(voiceTutorAgentProvider).status, TutorState.listening);
      await tester.pump();
      expect(steps, ['stop']);

      stopped.complete();
      await pause;
      await resume;
      expect(steps, ['stop', 'start']);
      expect(container.read(voiceTutorAgentProvider).status, TutorState.listening);

      // Obnovení a hned zase pauza: mikrofon zůstane vypnutý
      when(() => mockAudio.stop()).thenAnswer((_) async => steps.add('stop'));
      await agent.pauseSession();
      final resumeAgain = agent.resumeSession();
      final pauseAgain = agent.pauseSession();
      await resumeAgain;
      await pauseAgain;
      expect(container.read(voiceTutorAgentProvider).status, TutorState.paused);
      expect(steps.last, 'stop');
      await tester.pump(const Duration(seconds: 1));

      await agent.stopSession('test');
    });

    testWidgets('the corrected transcript replaces the live one in the bubble and in the lesson', (tester) async {
      when(() => mockTranscriber.transcribe(any(), previousTutorLine: any(named: 'previousTutorLine')))
          .thenAnswer((_) async => 'Cože? To nevím.');
      final agent = container.read(voiceTutorAgentProvider.notifier);
      await agent.startSession();

      await speakAndPause(tester);
      userTranscript!('¿Qué?');
      tutorText!('Let me explain.');
      await tester.pump();

      final messages = container.read(voiceTutorAgentProvider).messages;
      expect(messages.first.isUser, isTrue);
      expect(messages.first.text, 'Cože? To nevím.');
      verify(() => mockRepo.addTranscript(
        sessionId: 123,
        speaker: 'user',
        content: 'Cože? To nevím.',
        timestamp: any(named: 'timestamp'),
      )).called(1);
      verifyNever(() => mockRepo.addTranscript(
        sessionId: any(named: 'sessionId'),
        speaker: 'user',
        content: '¿Qué?',
        timestamp: any(named: 'timestamp'),
      ));

      await agent.stopSession('test');
    });

    testWidgets('without a corrected transcript the live one is saved', (tester) async {
      final agent = container.read(voiceTutorAgentProvider.notifier);
      await agent.startSession();

      await speakAndPause(tester);
      userTranscript!('I need practice.');
      tutorText!('Sure!');
      await tester.pump();

      verify(() => mockRepo.addTranscript(
        sessionId: 123,
        speaker: 'user',
        content: 'I need practice.',
        timestamp: any(named: 'timestamp'),
      )).called(1);

      await agent.stopSession('test');
    });

    testWidgets('ending the lesson waits for the corrected transcript before closing it', (tester) async {
      final correction = Completer<String?>();
      when(() => mockTranscriber.transcribe(any(), previousTutorLine: any(named: 'previousTutorLine')))
          .thenAnswer((_) => correction.future);
      final agent = container.read(voiceTutorAgentProvider.notifier);
      await agent.startSession();
      speak();

      final stop = agent.stopSession('test');
      await tester.pump();
      verifyNever(() => mockRepo.closeSession(any()));

      correction.complete('Only one manager has Power BI.');
      await tester.pump();
      await stop;
      // Úvodní replika tutora čeká 1 s po startu, ať po testu nezůstane časovač
      await tester.pump(const Duration(seconds: 1));

      verifyInOrder([
        () => mockRepo.addTranscript(
              sessionId: 123,
              speaker: 'user',
              content: 'Only one manager has Power BI.',
              timestamp: any(named: 'timestamp'),
            ),
        () => mockRepo.closeSession(123),
      ]);
    });

    testWidgets('a dropped connection ends the open speech locally and the next speech opens a new one',
        (tester) async {
      final agent = container.read(voiceTutorAgentProvider.notifier);
      await agent.startSession();
      speak();

      connectionStatus!(false);
      expect(container.read(voiceTutorAgentProvider).status, TutorState.reconnecting);
      verifyNever(() => mockClient.sendActivityEnd());

      connectionStatus!(true);
      mic(quiet);
      speak();
      verify(() => mockClient.sendActivityStart()).called(2);

      await agent.stopSession('test');
      await tester.pump(const Duration(seconds: 1));
    });

    group('the words of the student while they speak', () {
      late _FakeCaptions captions;

      setUp(() {
        captions = _FakeCaptions();
        container = ProviderContainer(
          overrides: [...overrides, liveCaptionClientProvider.overrideWithValue(captions)],
        );
      });

      VoiceTutorState state() => container.read(voiceTutorAgentProvider);
      List<String> studentMessages() => [for (final m in state().messages) if (m.isUser) m.text];

      testWidgets('grow during the speech and become its bubble at the end', (tester) async {
        final correction = Completer<String?>();
        when(() => mockTranscriber.transcribe(any(), previousTutorLine: any(named: 'previousTutorLine')))
            .thenAnswer((_) => correction.future);
        final agent = container.read(voiceTutorAgentProvider.notifier);
        await agent.startSession();

        mic(noise);
        speak(3);
        captions.hears('Yes');
        expect(state().studentTranscript, isEmpty, reason: 'ještě není jisté, že jde o řeč');
        speak(4);
        expect(state().studentTranscript, 'Yes');
        // Přepis dostal repliku i s úvodem před zjištěnou řečí, každý blok jednou
        expect(captions.audio, [noise, ...List.filled(7, loud)]);

        captions.hears('Yesterday I was');
        expect(state().studentTranscript, 'Yesterday I was');
        expect(state().messages, isEmpty, reason: 'mezi zprávy patří až domluvená replika');

        mic(quiet);
        await tester.pump(const Duration(milliseconds: 2100));
        expect(state().studentTranscript, isEmpty);
        expect(studentMessages(), ['Yesterday I was']);

        // Konečné znění a přepis hlasového modelu dorazí až po konci řeči
        captions.hears('Yesterday I was at home.');
        userTranscript!('Jestrdej ay vos et hóm');
        expect(studentMessages(), ['Yesterday I was at home.']);

        correction.complete('Yesterday I was at home, sick.');
        await tester.pump();
        expect(studentMessages(), ['Yesterday I was at home, sick.']);

        await agent.stopSession('test');
      });

      testWidgets('stay on the screen during a pause and the reply continues after it', (tester) async {
        final agent = container.read(voiceTutorAgentProvider.notifier);
        await agent.startSession();
        speak();
        captions.hears('I like playing');

        await agent.pauseSession();
        await tester.pump(const Duration(minutes: 1));
        expect(state().status, TutorState.paused);
        expect(state().studentTranscript, 'I like playing');

        await agent.resumeSession();
        speak(5);
        captions.hears('I like playing computer games.');
        expect(captions.started, hasLength(1), reason: 'pořád tatáž replika');
        mic(quiet);
        await tester.pump(const Duration(milliseconds: 2100));
        await tester.pump();
        expect(studentMessages(), ['I like playing computer games.']);

        await agent.stopSession('test');
      });

      testWidgets('a pause right after the end of speech does not remove the reply', (tester) async {
        // Lekce 47: Pauza 34 ms po konci řeči, opravný přepis neslyšel řeč a zpráva zmizela
        final correction = Completer<String?>();
        when(() => mockTranscriber.transcribe(any(), previousTutorLine: any(named: 'previousTutorLine')))
            .thenAnswer((_) => correction.future);
        final agent = container.read(voiceTutorAgentProvider.notifier);
        await agent.startSession();
        speak();
        captions.hears('Subject.');
        mic(quiet);
        await tester.pump(const Duration(milliseconds: 2100));

        await agent.pauseSession();
        userTranscript!('sujeito');
        correction.complete('');
        await tester.pump();
        expect(studentMessages(), ['Subject.']);
        verify(() => mockRepo.addTranscript(
              sessionId: 123,
              speaker: 'user',
              content: 'Subject.',
              timestamp: any(named: 'timestamp'),
            )).called(1);

        await agent.stopSession('test');
      });

      testWidgets('a reply continued after a break grows on in the same bubble', (tester) async {
        when(() => mockTranscriber.transcribe(any(), previousTutorLine: any(named: 'previousTutorLine')))
            .thenAnswer((_) async => 'I was in Brno yesterday.');
        final agent = container.read(voiceTutorAgentProvider.notifier);
        await agent.startSession();
        speak();
        captions.hears('I was in Brno');
        mic(quiet);
        await tester.pump(const Duration(milliseconds: 2100));
        await tester.pump();
        expect(studentMessages(), ['I was in Brno yesterday.']);

        final wholeReply = Completer<String?>();
        when(() => mockTranscriber.transcribe(any(), previousTutorLine: any(named: 'previousTutorLine')))
            .thenAnswer((_) => wholeReply.future);
        speak(3);
        captions.hears('And we');
        expect(studentMessages(), ['I was in Brno yesterday.']);
        speak(4);
        expect(studentMessages(), isEmpty);
        expect(state().studentTranscript, 'I was in Brno yesterday. And we');

        captions.hears('And we cooked.');
        mic(quiet);
        await tester.pump(const Duration(milliseconds: 2100));
        expect(state().studentTranscript, isEmpty);
        expect(studentMessages(), ['I was in Brno yesterday. And we cooked.']);

        wholeReply.complete('I was in Brno yesterday and we cooked.');
        await tester.pump();
        expect(studentMessages(), ['I was in Brno yesterday and we cooked.']);

        await agent.stopSession('test');
      });

      testWidgets('a short reply shows once the check finds speech, a noise never', (tester) async {
        final agent = container.read(voiceTutorAgentProvider.notifier);
        await agent.startSession();

        when(() => mockTranscriber.transcribe(any(), previousTutorLine: any(named: 'previousTutorLine')))
            .thenAnswer((_) async => '');
        speak(3);
        captions.hears('Hm');
        mic(quiet);
        await tester.pump(const Duration(milliseconds: 2100));
        await tester.pump();
        expect(state().messages, isEmpty);
        expect(state().studentTranscript, isEmpty);
        expect(captions.isOpen, isFalse);

        when(() => mockTranscriber.transcribe(any(), previousTutorLine: any(named: 'previousTutorLine')))
            .thenAnswer((_) async => 'Yes.');
        speak(3);
        mic(quiet);
        await tester.pump(const Duration(milliseconds: 2100));
        await tester.pump();
        expect(studentMessages(), ['Yes.']);
        expect(state().studentTranscript, isEmpty);

        await agent.stopSession('test');
      });

      testWidgets('a lost connection to Tudor leaves them as a bubble', (tester) async {
        final agent = container.read(voiceTutorAgentProvider.notifier);
        await agent.startSession();
        speak();
        captions.hears('I was in Brno');

        connectionStatus!(false);
        expect(state().studentTranscript, isEmpty);
        expect(studentMessages(), ['I was in Brno']);
        expect(captions.isOpen, isFalse);

        await agent.stopSession('test');
        await tester.pump(const Duration(seconds: 1));
      });

      testWidgets('nothing stays on the screen after the call ends in the middle of the speech', (tester) async {
        final agent = container.read(voiceTutorAgentProvider.notifier);
        await agent.startSession();
        speak();
        captions.hears('I must go');

        await agent.stopSession('test');
        expect(state().studentTranscript, isEmpty);
        expect(state().messages, isEmpty);
        verify(() => mockRepo.addTranscript(
              sessionId: 123,
              speaker: 'user',
              content: 'I must go',
              timestamp: any(named: 'timestamp'),
            )).called(1);
        await tester.pump(const Duration(seconds: 1));
      });
    });

    group('waiting for the tutor reply', () {
      setUp(() {
        // Vynucený reconnect ohlásí výpadek jako skutečný klient
        when(() => mockClient.forceReconnect()).thenAnswer((_) => connectionStatus!(false));
      });

      testWidgets('without a reply the connection is restored 11 s after the end of speech', (tester) async {
        final agent = container.read(voiceTutorAgentProvider.notifier);
        await agent.startSession();

        await speakAndPause(tester);
        await tester.pump(const Duration(milliseconds: 10800));
        verifyNever(() => mockClient.forceReconnect());
        await tester.pump(const Duration(milliseconds: 200));
        verify(() => mockClient.forceReconnect()).called(1);
        expect(container.read(voiceTutorAgentProvider).status, TutorState.reconnecting);

        await agent.stopSession('test');
      });

      testWidgets('asking again does not restart the wait and the tutor answers the reply after the reconnect',
          (tester) async {
        final agent = container.read(voiceTutorAgentProvider.notifier);
        await agent.startSession();

        // Lekce 18: model na „čočková polévka“ neodpověděl a student se po 4 s ticha
        // ozval znovu („Haló?“). Každá replika dřív lhůtu vynulovala, takže nikdy nedoběhla.
        await speakAndPause(tester);
        userTranscript!('czeska polivka');
        for (var i = 0; i < 2; i++) {
          await tester.pump(const Duration(seconds: 4));
          await speakAndPause(tester);
        }

        // Od první repliky uběhlo přes 11 s, na poslední má model ještě 5 s
        await tester.pump(const Duration(milliseconds: 4700));
        verifyNever(() => mockClient.forceReconnect());
        await tester.pump(const Duration(milliseconds: 400));
        verify(() => mockClient.forceReconnect()).called(1);
        expect(container.read(voiceTutorAgentProvider).status, TutorState.reconnecting);

        // Nové spojení dostane kontext a tutor hned odpoví na nezodpovězenou repliku
        connectionStatus!(true);
        verify(() => mockClient.sendClientContent(
              role: 'user',
              text: any(
                named: 'text',
                that: allOf(contains('czeska polivka'), contains(LiveTutorPrompts.answerAfterReconnect)),
              ),
              turnComplete: true,
            )).called(1);
        expect(container.read(voiceTutorAgentProvider).status, TutorState.thinking);

        await agent.stopSession('test');
      });

      testWidgets('a short reply checked during the reconnect does not lose the conversation context',
          (tester) async {
        final agent = container.read(voiceTutorAgentProvider.notifier);
        await agent.startSession();

        // Lekce 22: model neodpověděl, student mezitím krátce promluvil a ověření té repliky
        // doběhlo až během obnovy spojení. Stav se přepnul na thinking, nové spojení nedostalo
        // kontext a tutor studenta znovu pozdravil.
        await speakAndPause(tester);
        userTranscript!('I think Power Automate slowing down the process.');
        await tester.pump(const Duration(seconds: 9));

        final check = Completer<String?>();
        when(() => mockTranscriber.transcribe(any(), previousTutorLine: any(named: 'previousTutorLine')))
            .thenAnswer((_) => check.future);
        speak(3);
        mic(quiet);
        await tester.pump(const Duration(milliseconds: 2100));
        await tester.pump(const Duration(seconds: 2));
        verify(() => mockClient.forceReconnect()).called(1);

        // Nové spojení ještě nemá hotový setup, takže replika se serveru neodešle
        when(() => mockClient.sendActivityStart()).thenReturn(false);
        check.complete('Hello?');
        await tester.pump();
        expect(container.read(voiceTutorAgentProvider).status, TutorState.reconnecting);

        when(() => mockClient.sendActivityStart()).thenReturn(true);
        connectionStatus!(true);
        verify(() => mockClient.sendClientContent(
              role: 'user',
              text: any(
                named: 'text',
                that: allOf(contains('Power Automate'), contains(LiveTutorPrompts.answerAfterReconnect)),
              ),
              turnComplete: true,
            )).called(1);

        await agent.stopSession('test');
      });

      testWidgets('the student speaking when the wait runs out postpones the reconnect', (tester) async {
        final agent = container.read(voiceTutorAgentProvider.notifier);
        await agent.startSession();

        await speakAndPause(tester);
        await tester.pump(const Duration(seconds: 10));
        // Student mluví ještě ve chvíli, kdy lhůta doběhne
        speak();
        await tester.pump(const Duration(seconds: 1));
        speak(3);
        verifyNever(() => mockClient.forceReconnect());

        mic(quiet);
        await tester.pump(const Duration(milliseconds: 2100));
        await tester.pump(const Duration(milliseconds: 4800));
        verifyNever(() => mockClient.forceReconnect());
        await tester.pump(const Duration(milliseconds: 300));
        verify(() => mockClient.forceReconnect()).called(1);

        await agent.stopSession('test');
      });

      testWidgets('an end of speech the server never confirmed restores the connection right away',
          (tester) async {
        final agent = container.read(voiceTutorAgentProvider.notifier);
        await agent.startSession();

        // Tah se ztratil (lekce 19: server konec řeči nepotvrdil), student by čekal 11 s
        await speakAndPause(tester);
        userTranscript!('I watch the series.');
        activityEndUnconfirmed!();
        verify(() => mockClient.forceReconnect()).called(1);

        connectionStatus!(true);
        verify(() => mockClient.sendClientContent(
              role: 'user',
              text: any(
                named: 'text',
                that: allOf(contains('I watch the series.'), contains(LiveTutorPrompts.answerAfterReconnect)),
              ),
              turnComplete: true,
            )).called(1);

        await agent.stopSession('test');
      });

      testWidgets('an unconfirmed end after the tutor already replied changes nothing', (tester) async {
        final agent = container.read(voiceTutorAgentProvider.notifier);
        await agent.startSession();

        await speakAndPause(tester);
        tutorText!('Sure!');
        activityEndUnconfirmed!();
        verifyNever(() => mockClient.forceReconnect());

        await agent.stopSession('test');
      });

      testWidgets('tutor repeating a question once keeps the topic, repeating a third time changes it',
          (tester) async {
        final sentContent = <String>[];
        when(() => mockClient.sendClientContent(
              role: any(named: 'role'),
              text: any(named: 'text'),
              turnComplete: any(named: 'turnComplete'),
            )).thenAnswer((invocation) => sentContent.add(invocation.namedArguments[#text] as String));

        final agent = container.read(voiceTutorAgentProvider.notifier);
        await agent.startSession();

        // Tichá změna tématu míří do oblastí od plánovače témat (evidence je tu prázdná)
        bool isTopicChange(String t) => t.contains('Okamžitě opusti současné téma hovoru');

        Future<void> tutorSays(String line) async {
          tutorText!(line);
          turnComplete!();
          await tester.pump();
        }

        // 1. otázka
        await tutorSays('What kind of grilling do you enjoy on weekends?');
        // 1. zopakování (student např. nerozuměl) – téma zůstává
        await speakAndPause(tester);
        userTranscript!('Sorry, I did not hear you.');
        await tutorSays('I was asking what kind of grilling you enjoy on weekends?');
        expect(sentContent.where(isTopicChange), isEmpty);

        // 2. zopakování (potřetí totéž) – vynutí se tichá změna tématu a historie se vyčistí
        await speakAndPause(tester);
        userTranscript!('I stayed at home.');
        await tutorSays('So what kind of grilling do you enjoy on weekends?');
        expect(sentContent.where(isTopicChange), hasLength(1));
        expect(sentContent.firstWhere(isTopicChange), contains('z jedné z těchto oblastí'));

        // Po vyčištění historie další výskyt nespustí změnu tématu podruhé
        await tutorSays('What kind of grilling do you enjoy on weekends?');
        expect(sentContent.where(isTopicChange), hasLength(1));

        await agent.stopSession('test');
      });

      testWidgets('a tutor asking for the third time to repeat is brought back to the talk, the topic stays',
          (tester) async {
        // Lekce 36: student smrkal, tutor třikrát chtěl zopakovat odpověď. Změna tématu
        // a hned po ní i detekce frustrace z krátkých replik poslaly hovor jinam.
        final sentContent = <String>[];
        when(() => mockClient.sendClientContent(
              role: any(named: 'role'),
              text: any(named: 'text'),
              turnComplete: any(named: 'turnComplete'),
            )).thenAnswer((invocation) => sentContent.add(invocation.namedArguments[#text] as String));

        final agent = container.read(voiceTutorAgentProvider.notifier);
        await agent.startSession();

        Future<void> exchange(String student, String tutor) async {
          await speakAndPause(tester);
          userTranscript!(student);
          tutorText!(tutor);
          turnComplete!();
          await tester.pump();
        }

        await exchange('Hm.', "I'm sorry, I didn't quite catch that. Could you please repeat your last answer in English?");
        await exchange(
            'Jsem akorát smrkal.', "I'm sorry, I couldn't understand that. Could you please repeat your answer in English?");
        await exchange(
            'I am only smrkal.', "I'm sorry, I still didn't catch that. Could you please repeat your answer in English?");

        expect(sentContent.where((t) => t.contains(LiveTutorPrompts.breakRepairLoop)), hasLength(1));
        expect(sentContent.where((t) => t.contains(LiveTutorPrompts.changeTopicSilently)), isEmpty);

        // Krátké repliky ze zacyklení se do detekce frustrace nepočítají
        await exchange('No.', 'No worries! So, what was the best part of the film?');
        expect(agent.metrics.frustrationDetections, 0);
        expect(sentContent.where((t) => t.contains(LiveTutorPrompts.frustrationRecalibration)), isEmpty);

        await agent.stopSession('test');
      });

      group('director whisper', () {
        late _CapturingDirector director;
        late List<String> sentContent;

        setUp(() {
          director = _CapturingDirector();
          sentContent = [];
          when(() => mockClient.sendClientContent(
                role: any(named: 'role'),
                text: any(named: 'text'),
                turnComplete: any(named: 'turnComplete'),
              )).thenAnswer((invocation) => sentContent.add(invocation.namedArguments[#text] as String));
          container.dispose();
          container = ProviderContainer(
            overrides: [...overrides, voiceDirectorAgentProvider.overrideWith(() => director)],
          );
        });

        /// Jedna výměna: student promluví, tutor odpoví a domluví.
        Future<void> exchange(WidgetTester tester, String student, String tutor) async {
          await speakAndPause(tester);
          userTranscript!(student);
          tutorText!(tutor);
          turnComplete!();
          await tester.pump();
        }

        bool whisperSent(String whisper) => sentContent.any((text) => text.contains(whisper));

        testWidgets('a whisper ready after one student reply reaches the tutor', (tester) async {
          final agent = container.read(voiceTutorAgentProvider.notifier);
          await agent.startSession();
          await exchange(tester, 'I went to the lake.', 'Nice! Who did you go with?');
          final whisperFromFirstTurn = director.whisperCallbacks.first;

          await exchange(tester, 'With my wife.', 'Lovely! Was the water warm?');
          whisperFromFirstTurn('Ask about the boat.', null);
          await exchange(tester, 'Yes, quite warm.', 'Great!');
          expect(whisperSent('Ask about the boat.'), isTrue);

          await agent.stopSession('test');
        });

        testWidgets('a long question brings one hidden reminder, short ones and corrections none', (tester) async {
          // Lekce 46: 9 z 21 otázek mělo přes 15 slov, i když to systémový prompt omezuje
          Iterable<String> reminders() => sentContent.where((t) => t.contains('too long for this student'));
          final agent = container.read(voiceTutorAgentProvider.notifier);
          await agent.startSession();

          await exchange(tester, 'I like chilling.', 'Exactly! What do you do at home?');
          await exchange(tester, 'I see serials.', 'Pozor, v angličtině říkáme jinak. Zkus to zopakovat: I watch series.');
          expect(reminders(), isEmpty);

          await exchange(tester, 'I watch series.',
              'Spot on! Since chilling is so important, what do you like to do when you want to relax at home?');
          expect(reminders(), hasLength(1));
          expect(reminders().single, contains(LiveTutorPrompts.shorterQuestions(18)));

          await exchange(tester, 'I play games.', 'Nice! Which game do you like most?');
          expect(reminders(), hasLength(1));

          await agent.stopSession('test');
        });

        testWidgets('a whisper that arrives after the student spoke twice is dropped', (tester) async {
          // Lekce 19: rada „přejdi na narozeniny“ dorazila po pěti tazích, zrovna když se student loučil
          final agent = container.read(voiceTutorAgentProvider.notifier);
          await agent.startSession();
          await exchange(tester, 'I went to the lake.', 'Nice! Who did you go with?');
          final whisperFromFirstTurn = director.whisperCallbacks.first;

          await exchange(tester, 'With my wife.', 'Lovely! Was the water warm?');
          await exchange(tester, 'Yes, quite warm.', 'Great! Anything else?');
          whisperFromFirstTurn('Ask about the boat.', null);
          await exchange(tester, 'Bye, good night.', 'Good night!');
          expect(whisperSent('Ask about the boat.'), isFalse);

          await agent.stopSession('test');
        });

        testWidgets('a free talk gets areas from the topic history and the director gets them too', (tester) async {
          // Včera IT, před 6 dny výlet: IT odpočívá, cestování se může vrátit
          final now = DateTime.now();
          when(() => mockTopicHistory.getAll()).thenAnswer((_) async => [
                TopicRecord(
                    sessionId: 1, areaId: 'technologie', title: 'Stremio doplněk', discussedAt: now.subtract(const Duration(days: 1))),
                TopicRecord(sessionId: 2, areaId: 'cestovani', title: 'Výlet', discussedAt: now.subtract(const Duration(days: 6))),
              ]);
          final agent = container.read(voiceTutorAgentProvider.notifier)..selectScenario(-1, '__free_talk__');
          await agent.startSession();

          final prompt = verify(() => mockClient.connect(
                modelName: any(named: 'modelName'),
                systemPrompt: captureAny(named: 'systemPrompt'),
                voiceName: any(named: 'voiceName'),
              )).captured.last as String;
          expect(prompt, contains('KAM S HOVOREM, KDYŽ TÉMA DOJDE'));
          expect(prompt, contains('které sám neotvírej (když o nich začne student, zůstaň u nich): Technologie a internet'));

          await tester.pump(const Duration(seconds: 1));
          final opener = verify(() => mockClient.sendText(captureAny())).captured.last as String;
          expect(opener, contains('from one of these areas (Czech names): '));
          expect(opener, isNot(contains('Technologie a internet')));

          await exchange(tester, 'I like trains.', 'Trains are great! Where did you go last time?');
          expect(director.topicPlans.last?.offers.map((o) => o.area.id), contains('cestovani'));

          await agent.stopSession('test');
        });

        testWidgets('changing topic rotates offered areas so the next switch does not repeat them', (tester) async {
          final sentContent = <String>[];
          when(() => mockClient.sendClientContent(
                role: any(named: 'role'),
                text: any(named: 'text'),
                turnComplete: any(named: 'turnComplete'),
              )).thenAnswer((invocation) => sentContent.add(invocation.namedArguments[#text] as String));

          final agent = container.read(voiceTutorAgentProvider.notifier)..selectScenario(-1, '__free_talk__');
          await agent.startSession();
          await tester.pump(const Duration(seconds: 1));
          tutorText!('Hey! How is your day going?');
          turnComplete!();
          await tester.pump();

          agent.forceTopicChange();
          await tester.pump();
          tutorText!('Sure, let us switch gears! What place would you like to visit?');
          turnComplete!();
          await tester.pump();

          agent.forceTopicChange();
          await tester.pump();

          final switches = sentContent.where((t) => t.contains("tapped 'Next Topic'")).toList();
          expect(switches, hasLength(2));
          expect(switches[1], isNot(equals(switches[0])));

          await agent.stopSession('test');
        });

        testWidgets('a prepared topic discussed in a call is consumed when the call stops', (tester) async {
          when(() => mockProfileRepo.getUserProfile()).thenAnswer((_) async => UserProfile(
                id: 1,
                displayName: 'Student',
                nativeLanguage: 'cs',
                targetLevel: 'B1',
                recurringErrors: '[]',
                vocabulary: '[]',
                topicPreferences: '[]',
                totalSessions: 1,
                userFacts: '[]',
                preparedTopic: '{"title":"Výlet","openerEn":"Where did you go?","rationale":"Test","areaId":"cestovani"}',
              ));
          when(() => mockProfileRepo.clearPreparedTopic()).thenAnswer((_) async {});

          final agent = container.read(voiceTutorAgentProvider.notifier);
          await agent.startSession();
          // Hlavička hovoru ukazuje téma, kterým hovor začal, ne to vybrané na příště
          expect(container.read(voiceTutorAgentProvider).topicTitle, 'Výlet');
          await exchange(tester, 'I went to the mountains.', 'Nice! How was the weather?');

          await agent.stopSession('test');
          await tester.pump();

          verify(() => mockProfileRepo.clearPreparedTopic()).called(1);
        });

        testWidgets('a call about a topic from a past lesson tells the tutor what that lesson was about',
            (tester) async {
          final topic = PreparedTopic(
            title: 'Star Wars Outlaws: jak to dopadlo?',
            openerEn: 'Last week you told me about Star Wars Outlaws. What happened next?',
            rationale: '',
            preparedAt: DateTime(2026, 12, 26),
            areaId: 'technologie',
            lesson: PastLesson(
              sessionId: 46,
              startedAt: DateTime(2026, 12, 18, 18),
              topic: 'Hraní hry Star Wars Outlaws',
              summary: 'Student řešil zradu herní postavy.',
            ),
          );
          when(() => mockProfileRepo.getUserProfile()).thenAnswer((_) async => UserProfile(
                id: 1,
                displayName: 'Student',
                nativeLanguage: 'cs',
                targetLevel: 'B1',
                recurringErrors: '[]',
                vocabulary: '[]',
                topicPreferences: '[]',
                totalSessions: 1,
                userFacts: '[]',
                preparedTopic: TopicSelection(topics: {TopicKind.past: topic}).encode(),
              ));

          final agent = container.read(voiceTutorAgentProvider.notifier);
          await agent.startSession();

          final prompt = verify(() => mockClient.connect(
                modelName: any(named: 'modelName'),
                systemPrompt: captureAny(named: 'systemPrompt'),
                voiceName: any(named: 'voiceName'),
              )).captured.last as String;
          expect(prompt, contains('MINULÁ LEKCE, NA KTEROU HOVOR NAVAZUJE (18. 12.)'));
          expect(prompt, contains('Student řešil zradu herní postavy.'));

          await tester.pump(const Duration(seconds: 1));
          final opener = verify(() => mockClient.sendText(captureAny())).captured.last as String;
          expect(opener, contains('Last week you told me about Star Wars Outlaws.'));

          // Po změně tématu už název v hlavičce neplatí
          await exchange(tester, 'I finished the story.', 'Great! Did you like the ending?');
          agent.forceTopicChange();
          expect(container.read(voiceTutorAgentProvider).topicTitle, isEmpty);

          await agent.stopSession('test');
        });

        testWidgets('a call about a chosen news story gives the tutor the story itself', (tester) async {
          // Model o zprávě nic neví, vyšla po jeho natrénování
          final selection = TopicSelection(
            topics: {
              TopicKind.past: PreparedTopic(
                  title: 'Výlet', openerEn: 'Where did you go?', rationale: '', preparedAt: DateTime(2026, 12, 13)),
              TopicKind.news: PreparedTopic(
                kind: TopicKind.news,
                title: 'Uprchlý tygr',
                openerEn: 'Have you heard about the escaped tiger?',
                rationale: '',
                preparedAt: DateTime(2026, 12, 13),
                news: TopicNews(
                  headline: 'Escaped tiger recaptured alive in India',
                  summary: 'A tiger was on the loose for a week.',
                  source: 'BBC News',
                  link: 'https://example.com/tiger',
                  publishedAt: DateTime(2026, 12, 12),
                ),
              ),
            },
            preferredKind: TopicKind.news,
          );
          when(() => mockProfileRepo.getUserProfile()).thenAnswer((_) async => UserProfile(
                id: 1,
                displayName: 'Student',
                nativeLanguage: 'cs',
                targetLevel: 'B1',
                recurringErrors: '[]',
                vocabulary: '[]',
                topicPreferences: '[]',
                totalSessions: 1,
                userFacts: '[]',
                preparedTopic: selection.encode(),
              ));

          final agent = container.read(voiceTutorAgentProvider.notifier);
          await agent.startSession();

          final prompt = verify(() => mockClient.connect(
                modelName: any(named: 'modelName'),
                systemPrompt: captureAny(named: 'systemPrompt'),
                voiceName: any(named: 'voiceName'),
              )).captured.last as String;
          expect(prompt, contains('ZPRÁVA, KTEROU HOVOR ZAČÍNÁ'));
          expect(prompt, contains('A tiger was on the loose for a week.'));

          await tester.pump(const Duration(seconds: 1));
          final opener = verify(() => mockClient.sendText(captureAny())).captured.last as String;
          expect(opener, contains('Have you heard about the escaped tiger?'));

          await agent.stopSession('test');
        });

        group('lesson with flashcards', () {
          setUp(() {
            when(() => mockFlashcardRepo.getDueFlashcards()).thenAnswer((_) async => [
                  _dueCard(7, 'vzít si volno', 'take a sick day'),
                  // Celou větu lekce neprojde
                  _dueCard(8, 'Čím začneme?', 'To start things off, what is your first sentence?'),
                  _dueCard(11, 'jednou týdně', 'once a week'),
                ]);
          });

          String sentPrompt() => verify(() => mockClient.connect(
                modelName: any(named: 'modelName'),
                systemPrompt: captureAny(named: 'systemPrompt'),
                voiceName: any(named: 'voiceName'),
              )).captured.last as String;

          testWidgets('the tutor gets the cards in order and opens with the first one', (tester) async {
            final agent = container.read(voiceTutorAgentProvider.notifier)..selectLesson();
            await agent.startSession();

            expect(container.read(voiceTutorAgentProvider).lessonCards.map((c) => c.id), [7, 11]);
            expect(sentPrompt(), contains('1. vzít si volno → take a sick day\n2. jednou týdně → once a week\n'));
            await tester.pump(const Duration(seconds: 1));
            verify(() => mockClient.sendText(LiveTutorPrompts.lessonOpening)).called(1);

            await agent.stopSession('test');
            expect(container.read(voiceTutorAgentProvider).lessonMode, isFalse);
          });

          testWidgets('the director waits until the lesson is done, the tutor hears each said expression',
              (tester) async {
            final agent = container.read(voiceTutorAgentProvider.notifier)..selectLesson();
            await agent.startSession();

            await exchange(tester, 'I would take a sick day.', 'Great! Now, how often do you go swimming?');
            // Česky: anglický výraz by tutor řekl dřív než student
            expect(whisperSent('Lekce: student už zvládl "vzít si volno". Zbývá: "jednou týdně".'), isTrue);
            expect(container.read(voiceTutorAgentProvider).lessonCompleted, 1);
            for (var i = 0; i < 3; i++) {
              await exchange(tester, 'Hmm, every Monday.', 'Nice. Try another way to say it.');
            }
            expect(director.cardPools, isEmpty);

            await exchange(tester, 'Once a week, on Mondays.', 'Perfect! That was the last one.');
            expect(container.read(voiceTutorAgentProvider).lessonFinished, isTrue);
            expect(whisperSent('všechny kartičky'), isTrue);

            // Po lekci hovor pokračuje pokecem a zase s režisérem
            await exchange(tester, 'Thanks, that was fun.', 'Glad you liked it!');
            expect(director.cardPools, isNotEmpty);

            await agent.stopSession('test');
          });

          testWidgets('the most frequent grammar error of the last lessons becomes the lesson goal',
              (tester) async {
            ErrorLog error(int id, String category) => ErrorLog(
                  id: id,
                  sessionId: 1,
                  errorType: 'grammar',
                  userSaid: '',
                  correctForm: '',
                  explanation: '',
                  timestamp: DateTime(2026, 11, 6),
                  inFlashcard: false,
                  category: category,
                );
            when(() => mockRepo.getRecentCategorizedErrors())
                .thenAnswer((_) async => [error(1, 'preposition'), error(2, 'preposition'), error(3, 'tense')]);
            final agent = container.read(voiceTutorAgentProvider.notifier)..selectLesson();
            await agent.startSession();

            final prompt = sentPrompt();
            expect(prompt, contains('GRAMATICKÝ CÍL LEKCE'));
            expect(prompt, contains('předložky at/on/in'));
            await tester.pump(const Duration(seconds: 1));

            await agent.stopSession('test');
          });

          testWidgets('the lesson judge accepts a card said in other words, only when the words do not match',
              (tester) async {
            final judge = _FakeLessonJudge(7);
            container.dispose();
            container = ProviderContainer(overrides: [
              ...overrides,
              voiceDirectorAgentProvider.overrideWith(() => director),
              lessonCardJudgeProvider.overrideWithValue(judge),
            ]);
            final agent = container.read(voiceTutorAgentProvider.notifier)..selectLesson();
            await agent.startSession();

            // Doslovně „once a week“: rozhodčí se neptá
            await exchange(tester, 'We meet once a week.', 'Spot on! Next one.');
            expect(judge.asked, isEmpty);

            // Jinými slovy: rozhodčí kartičku uzná
            await exchange(tester, 'I would stay at home and call my boss that I am ill.', 'Great!');
            await tester.pump();
            expect(judge.asked, ['I would stay at home and call my boss that I am ill.']);
            verify(() => mockFlashcardRepo.reviewFlashcard(flashcardId: 7, rating: 2)).called(1);
            expect(container.read(voiceTutorAgentProvider).lessonCompleted, 2);
            expect(container.read(voiceTutorAgentProvider).lessonFinished, isTrue);

            await agent.stopSession('test');
          });

          testWidgets('a short word is practised in the lesson, but not in the conversation after it', (tester) async {
            when(() => mockFlashcardRepo.getDueFlashcards())
                .thenAnswer((_) async => [_dueCard(168, 'kapr', 'carp'), _dueCard(2, 'zábavný', 'fun')]);
            final judge = _FakeLessonJudge(168);
            container.dispose();
            container = ProviderContainer(overrides: [
              ...overrides,
              voiceDirectorAgentProvider.overrideWith(() => director),
              lessonCardJudgeProvider.overrideWithValue(judge),
            ]);
            final agent = container.read(voiceTutorAgentProvider.notifier)..selectLesson();
            await agent.startSession();
            expect(sentPrompt(), contains('1. kapr → carp\n2. zábavný → fun\n'));

            await exchange(tester, 'We ate carp.', 'Spot on! Next one.');
            await tester.pump();
            verify(() => mockFlashcardRepo.reviewFlashcard(flashcardId: 168, rating: 2)).called(1);
            judge.answer = 2;
            await exchange(tester, 'The day was fun.', 'Perfect! That was the last one.');
            await tester.pump();
            expect(container.read(voiceTutorAgentProvider).lessonFinished, isTrue);
            expect(judge.asked, ['We ate carp.', 'The day was fun.']);

            // „fun“ student v pokecu řekne pořád, kartička by se splnila náhodou
            await exchange(tester, 'It was a lot of fun again.', 'Glad to hear that!');
            await tester.pump();
            expect(judge.asked, hasLength(2));
            expect(director.cardPools.expand((pool) => pool), isEmpty);

            await agent.stopSession('test');
          });

          testWidgets('when the time is up the tutor wraps the lesson up', (tester) async {
            VoiceTutorAgent.lessonDuration = Duration.zero;
            addTearDown(() => VoiceTutorAgent.lessonDuration = const Duration(minutes: VoiceTutorAgent.lessonMinutes));
            final agent = container.read(voiceTutorAgentProvider.notifier)..selectLesson();
            await agent.startSession();

            await exchange(tester, 'I am not sure.', 'Take your time.');
            expect(whisperSent(LiveTutorPrompts.lessonTimeUp), isTrue);
            expect(container.read(voiceTutorAgentProvider).lessonFinished, isTrue);

            await agent.stopSession('test');
          });

          testWidgets('without cards to practise the lesson is an ordinary conversation', (tester) async {
            when(() => mockFlashcardRepo.getDueFlashcards())
                .thenAnswer((_) async => [_dueCard(8, 'Čím začneme?', 'To start things off, what is your first sentence?')]);
            final agent = container.read(voiceTutorAgentProvider.notifier)..selectLesson();
            await agent.startSession();

            expect(container.read(voiceTutorAgentProvider).lessonCards, isEmpty);
            expect(sentPrompt(), isNot(contains('REŽIM LEKCE')));
            await tester.pump(const Duration(seconds: 1));

            await agent.stopSession('test');
          });
        });

        group('flashcards in the conversation', () {
          setUp(() {
            when(() => mockFlashcardRepo.getDueFlashcards()).thenAnswer((_) async => [
                  _dueCard(7, 'vzít si volno ze zdravotních důvodů', 'take a sick day'),
                  _dueCard(8, 'alespoň', 'least'),
                  _dueCard(9, 'zazimovat', 'winterize', type: 'pronunciation'),
                ]);
          });

          testWidgets('the director gets only cards the conversation can check', (tester) async {
            final agent = container.read(voiceTutorAgentProvider.notifier);
            await agent.startSession();
            await exchange(tester, 'I went to the lake.', 'Nice! Who did you go with?');

            // Krátké běžné slovo ani výslovnost hovor neověří
            expect(director.cardPools.single.map((c) => c.id), [7]);

            await agent.stopSession('test');
          });

          testWidgets('a card phrase the student says himself completes the card', (tester) async {
            final agent = container.read(voiceTutorAgentProvider.notifier);
            await agent.startSession();
            await exchange(tester, "I'm ill, I will take a sick day tomorrow.", 'Oh no, get well soon!');

            verify(() => mockFlashcardRepo.reviewFlashcard(flashcardId: 7, rating: 2)).called(1);
            expect(container.read(voiceTutorAgentProvider).completedCards.map((c) => c.id), [7]);

            await exchange(tester, 'Yes, I take a sick day.', 'Good idea.');
            // Splněná kartička se ohodnotí jen jednou
            verifyNever(() => mockFlashcardRepo.reviewFlashcard(flashcardId: 7, rating: 2));

            await agent.stopSession('test');
          });

          testWidgets('repeating the phrase after the tutor does not complete the card', (tester) async {
            final agent = container.read(voiceTutorAgentProvider.notifier);
            await agent.startSession();
            await exchange(tester, 'I am ill.', 'Pozor, řekneme take a sick day. Zkus to říct: I will take a sick day.');
            await exchange(tester, 'I will take a sick day.', 'Spot on!');

            verifyNever(() => mockFlashcardRepo.reviewFlashcard(
                  flashcardId: any(named: 'flashcardId'),
                  rating: any(named: 'rating'),
                ));
            expect(container.read(voiceTutorAgentProvider).completedCards, isEmpty);

            await agent.stopSession('test');
          });

          testWidgets('a whisper with a card asks the tutor not to say the phrase first', (tester) async {
            final agent = container.read(voiceTutorAgentProvider.notifier);
            await agent.startSession();
            await exchange(tester, 'I work a lot.', 'That sounds tiring. Do you rest enough?');
            final card = director.cardPools.single.single;
            final whisperFromFirstTurn = director.whisperCallbacks.single;

            await exchange(tester, 'Not really.', 'I see.');
            whisperFromFirstTurn('Ask what he does when he feels ill on a workday.', card);
            await exchange(tester, 'Maybe.', 'Hmm.');

            expect(
              sentContent.any((text) =>
                  text.contains('Ask what he does when he feels ill on a workday.') &&
                  text.contains('"take a sick day"') &&
                  text.contains('do not say it first')),
              isTrue,
            );
            // Vpletená kartička se v tomto hovoru znovu nenabídne (a další až za dvě minuty)
            expect(director.cardPools.last, isEmpty);

            await agent.stopSession('test');
          });

          testWidgets('a single-word card in a conversation is verified by the judge for part of speech',
              (tester) async {
            when(() => mockFlashcardRepo.getDueFlashcards()).thenAnswer((_) async => [
                  _dueCard(10, 'programovat', 'program'),
                ]);
            final judge = _FakeLessonJudge(null);
            container.dispose();
            container = ProviderContainer(overrides: [
              ...overrides,
              voiceDirectorAgentProvider.overrideWith(() => director),
              lessonCardJudgeProvider.overrideWithValue(judge),
            ]);

            final agent = container.read(voiceTutorAgentProvider.notifier);
            await agent.startSession();

            // Podstatné jméno „program“ nesplní sloveso „programovat“ – rozhodčí ho zamítne
            await exchange(tester, 'Some AI generate program.', 'Interesting!');
            await tester.pump();
            expect(judge.asked, ['Some AI generate program.']);
            expect(container.read(voiceTutorAgentProvider).completedCards, isEmpty);
            verifyNever(() => mockFlashcardRepo.reviewFlashcard(
                  flashcardId: any(named: 'flashcardId'),
                  rating: any(named: 'rating'),
                ));

            // Správný slovní druh (sloveso) rozhodčí potvrdí
            judge.answer = 10;
            await exchange(tester, 'I want to program my own tool.', 'Nice goal!');
            await tester.pump();
            expect(judge.asked, ['Some AI generate program.', 'I want to program my own tool.']);
            expect(container.read(voiceTutorAgentProvider).completedCards.map((c) => c.id), [10]);
            verify(() => mockFlashcardRepo.reviewFlashcard(flashcardId: 10, rating: 2)).called(1);

            await agent.stopSession('test');
          });
        });
      });

      testWidgets('a reply from the tutor ends the wait', (tester) async {
        final agent = container.read(voiceTutorAgentProvider.notifier);
        await agent.startSession();

        await speakAndPause(tester);
        tutorText!('Sure!');
        await tester.pump(const Duration(seconds: 12));
        verifyNever(() => mockClient.forceReconnect());

        await agent.stopSession('test');
      });

      group('session continuity (trial)', () {
        setUp(() {
          when(() => mockClient.sendClientContent(
                role: any(named: 'role'),
                text: any(named: 'text'),
                turnComplete: any(named: 'turnComplete'),
              )).thenAnswer((_) {});
        });

        testWidgets('the lesson passes the setting to the connection', (tester) async {
          when(() => mockPrefs.getBool('live_session_continuity')).thenReturn(true);
          final agent = container.read(voiceTutorAgentProvider.notifier);
          await agent.startSession();

          verify(() => mockClient.sessionContinuity = true).called(1);

          await agent.stopSession('test');
          await tester.pump(const Duration(seconds: 1));
        });

        testWidgets('a connection that resumed the same conversation gets no briefing', (tester) async {
          final agent = container.read(voiceTutorAgentProvider.notifier);
          await agent.startSession();
          await speakAndPause(tester);
          userTranscript!('I like cooking.');
          tutorText!('Nice! What do you cook?');
          turnComplete!();

          // Síť vypadla a nové spojení se přihlásilo tokenem: server hovor zná
          connectionStatus!(false);
          expect(container.read(voiceTutorAgentProvider).status, TutorState.reconnecting);
          when(() => mockClient.resumedSession).thenReturn(true);
          connectionStatus!(true);

          expect(container.read(voiceTutorAgentProvider).status, TutorState.listening);
          verifyNever(() => mockClient.sendClientContent(
                role: any(named: 'role'),
                text: any(named: 'text'),
                turnComplete: any(named: 'turnComplete'),
              ));

          await agent.stopSession('test');
        });

        testWidgets('a resumed connection still answers the reply the old one left unanswered', (tester) async {
          final agent = container.read(voiceTutorAgentProvider.notifier);
          await agent.startSession();
          await speakAndPause(tester);
          userTranscript!('What does it mean?');

          // Spojení spadlo dřív, než tutor odpověděl
          connectionStatus!(false);
          when(() => mockClient.resumedSession).thenReturn(true);
          connectionStatus!(true);

          // Bez shrnutí hovoru, jen pokyn odpovědět na poslední repliku
          verify(() => mockClient.sendClientContent(
                role: 'user',
                text: any(
                  named: 'text',
                  that: allOf(
                    contains(LiveTutorPrompts.answerAfterResume('What does it mean?')),
                    isNot(contains('Recent Exchanges')),
                  ),
                ),
                turnComplete: true,
              )).called(1);
          expect(container.read(voiceTutorAgentProvider).status, TutorState.thinking);

          await agent.stopSession('test');
        });

        testWidgets('a model that stays silent gets a fresh connection, not the stuck conversation', (tester) async {
          final agent = container.read(voiceTutorAgentProvider.notifier);
          await agent.startSession();

          await speakAndPause(tester);
          await tester.pump(const Duration(seconds: 11));

          verifyInOrder([
            () => mockClient.forgetSession(),
            () => mockClient.forceReconnect(),
          ]);

          await agent.stopSession('test');
        });
      });

      testWidgets('a new connection after the tutor replied gets the conversation context', (tester) async {
        final agent = container.read(voiceTutorAgentProvider.notifier);
        await agent.startSession();

        await speakAndPause(tester);
        userTranscript!('I like cooking.');
        tutorText!('Nice! What do you cook?');
        turnComplete!();
        verifyNever(() => mockClient.forceReconnect());

        // Spojení spadlo a nové se tokenem nepřihlásilo
        connectionStatus!(false);
        expect(container.read(voiceTutorAgentProvider).status, TutorState.reconnecting);

        // Dřív nové spojení znalo jen systémový prompt („Would you like to continue in English?“)
        connectionStatus!(true);
        verify(() => mockClient.sendClientContent(
              role: 'user',
              text: any(named: 'text', that: contains('What do you cook?')),
              turnComplete: false,
            )).called(1);
        expect(container.read(voiceTutorAgentProvider).status, TutorState.listening);

        await agent.stopSession('test');
      });
    });
  });
}
