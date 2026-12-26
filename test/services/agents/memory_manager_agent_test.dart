import 'dart:async';
import 'dart:convert';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:aj_tudor/core/config_providers.dart';
import 'package:aj_tudor/data/database/app_database.dart';
import 'package:aj_tudor/data/repositories/session_repository.dart';
import 'package:aj_tudor/data/repositories/profile_repository.dart';
import 'package:aj_tudor/data/repositories/flashcard_repository.dart';
import 'package:aj_tudor/data/repositories/topic_history_repository.dart';
import 'package:aj_tudor/data/data_providers.dart';
import 'package:aj_tudor/services/gemini/gemini_providers.dart';
import 'package:aj_tudor/services/agents/memory_manager_agent.dart';
import 'package:aj_tudor/services/agents/scenario_planner_agent.dart';
import 'package:aj_tudor/services/agents/topic_preparation_agent.dart';
import 'package:aj_tudor/services/gemini/gemini_batch_client.dart';
import 'package:aj_tudor/services/system/wakelock_service.dart';

class MockGeminiBatchClient extends Mock implements GeminiBatchClient {}
class MockScenarioPlannerAgent extends Mock implements ScenarioPlannerAgent {}

class FakeTopicPreparationAgent extends TopicPreparationAgent {
  int prepareAfterLessonCalls = 0;

  @override
  TopicPreparationState build() => const TopicPreparationState();

  @override
  Future<void> prepareAfterLesson() async {
    prepareAfterLessonCalls++;
  }
}

/// Zaznamená, kdo drží displej rozsvícený.
class _FakeWakelock implements WakelockService {
  final List<Object> holders = [];
  final List<Object> enabled = [];

  @override
  void enable([Object holder = 'hovor']) {
    holders.add(holder);
    enabled.add(holder);
  }

  @override
  void disable([Object holder = 'hovor']) => holders.remove(holder);
}

void main() {
  late AppDatabase db;
  late SessionRepository repo;
  late ProfileRepository profileRepo;
  late FlashcardRepository flashcardRepo;
  late MockGeminiBatchClient mockGemini;
  late MockScenarioPlannerAgent mockScenarioPlanner;
  late FakeTopicPreparationAgent fakeTopicAgent;
  late ProviderContainer container;
  late SharedPreferences prefs;

  late _FakeWakelock wakelock;

  /// Kontejner nad stejnou databází a nastavením aplikace (další je jako nové spuštění aplikace).
  ProviderContainer createContainer() => ProviderContainer(
        overrides: [
          sessionRepositoryProvider.overrideWithValue(repo),
          databaseProvider.overrideWithValue(db),
          sharedPreferencesProvider.overrideWithValue(prefs),
          geminiAnalysisClientProvider.overrideWithValue(mockGemini),
          scenarioPlannerAgentProvider.overrideWithValue(mockScenarioPlanner),
          topicPreparationAgentProvider.overrideWith(() => fakeTopicAgent),
          wakelockServiceProvider.overrideWithValue(wakelock),
        ],
      );

  setUp(() async {
    wakelock = _FakeWakelock();
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repo = SessionRepository(db);
    profileRepo = ProfileRepository(db);
    flashcardRepo = FlashcardRepository(db);
    mockGemini = MockGeminiBatchClient();
    mockScenarioPlanner = MockScenarioPlannerAgent();
    fakeTopicAgent = FakeTopicPreparationAgent();
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();

    when(() => mockScenarioPlanner.planScenarios()).thenAnswer((_) async {});

    container = createContainer();
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  group('MemoryManagerAgent Tests', () {
    test('analyzeSession does nothing when geminiAnalysisClient is null', () async {
      final containerNoKey = ProviderContainer(
        overrides: [
          sessionRepositoryProvider.overrideWithValue(repo),
          databaseProvider.overrideWithValue(db),
          sharedPreferencesProvider.overrideWithValue(prefs),
          geminiAnalysisClientProvider.overrideWithValue(null),
          wakelockServiceProvider.overrideWithValue(wakelock),
        ],
      );
      addTearDown(containerNoKey.dispose);

      final agent = containerNoKey.read(memoryManagerAgentProvider);
      await agent.analyzeSession(1);

      verifyNever(() => mockGemini.sendMessage(any(),
          responseSchema: any(named: 'responseSchema'),
          systemPrompt: any(named: 'systemPrompt')));
    });

    test('analyzeSession exits early if session has empty transcripts', () async {
      final s = (await repo.startNewSession()).getOrThrow();
      final agent = container.read(memoryManagerAgentProvider);

      await agent.analyzeSession(s);

      verifyNever(() => mockGemini.sendMessage(any(),
          responseSchema: any(named: 'responseSchema'),
          systemPrompt: any(named: 'systemPrompt')));
    });

    test('analyzeSession handles short session (<2 user messages) without overwriting memory briefing', () async {
      final s = (await repo.startNewSession()).getOrThrow();
      await profileRepo.updateUserMemory('Preserved initial briefing');

      // Only 1 user message -> too short
      await repo.addTranscript(sessionId: s, speaker: 'tutor', content: 'Hello!');
      await repo.addTranscript(sessionId: s, speaker: 'user', content: 'Hi');

      const mockResponse = '''{
        "topicSummary": "Brief greeting",
        "fluencyScore": 0.5,
        "estimatedLevel": "B1",
        "totalErrors": 0,
        "briefing": "Should not be saved",
        "tutorFeedback": "",
        "resolvedErrors": [],
        "vocabulary": [],
        "newLearnedUserFacts": [],
        "errors": []
      }''';

      when(() => mockGemini.sendMessage(
        any(),
        responseSchema: any(named: 'responseSchema'),
        systemPrompt: any(named: 'systemPrompt'),
      )).thenAnswer((_) async => mockResponse);

      final agent = container.read(memoryManagerAgentProvider);
      await agent.analyzeSession(s);

      // Session analysis should still be updated
      final sessions = await repo.watchAllSessions().first;
      expect(sessions.first.topicSummary, 'Brief greeting');
      expect(sessions.first.fluencyScore, 0.5);

      // But memory briefing should NOT be overwritten because session was too short
      final profile = await profileRepo.getUserProfile();
      expect(profile?.memoryBriefing, 'Preserved initial briefing');
    });

    test('analyzeSession fully processes normal session, updates db, extracts facts, creates flashcards, and prunes resolved errors', () async {
      final s = (await repo.startNewSession()).getOrThrow();
      await profileRepo.updateUserMemory('Initial long-term briefing');
      await profileRepo.updateUserRecurringErrors(['Past simple errors', 'Articles a/the']);

      // 3 user messages and 2 tutor messages
      await repo.addTranscript(sessionId: s, speaker: 'tutor', content: 'Tell me about your job.');
      await repo.addTranscript(sessionId: s, speaker: 'user', content: 'I am work as a software engineer for 5 years.');
      await repo.addTranscript(sessionId: s, speaker: 'tutor', content: 'That sounds interesting! What else?');
      await repo.addTranscript(sessionId: s, speaker: 'user', content: 'I really like drinking espresso every morning.');
      await repo.addTranscript(sessionId: s, speaker: 'user', content: 'I went yesterday to Brno by train.');

      final mockAnalysisJson = jsonEncode({
        "topicSummary": "Práce a každodenní rutina",
        "fluencyScore": 0.85,
        "estimatedLevel": "B2",
        "totalErrors": 1,
        "briefing": "Student byl velmi komunikativní a reagoval pohotově.",
        "tutorFeedback": "Mluv trochu pomaleji.",
        "resolvedErrors": [1, 7, "nesmysl"],
        "vocabulary": ["engineer", "espresso"],
        "newLearnedUserFacts": ["Pracuje jako softwarový inženýr", "Rád pije espresso"],
        "errors": [
          {
            "type": "grammar",
            "userSaid": "I am work as a software engineer for 5 years.",
            "targetWordOrPhrase": "work as",
            "correctForm": "I have been working as a software engineer for 5 years.",
            "explanation": "Předpřítomný průběhový čas vyjadřující děj trvající až do současnosti.",
            "czechTranslation": "pracovat jako"
          }
        ],
        "topics": [
          {"area": "prace", "title": "Práce softwarového inženýra", "startedBy": "tutor"},
          {"area": "cestovani", "title": "Výlet vlakem do Brna", "startedBy": "student"},
          {"area": "neznama", "title": "Oblast, která v katalogu není", "startedBy": "tutor"}
        ]
      });

      when(() => mockGemini.sendMessage(
        any(),
        responseSchema: any(named: 'responseSchema'),
        systemPrompt: any(named: 'systemPrompt'),
      )).thenAnswer((_) async => mockAnalysisJson);

      final agent = container.read(memoryManagerAgentProvider);
      await agent.analyzeSession(s);

      // 0. Témata lekce jsou v evidenci s časem začátku lekce (neznámá oblast se zahodí)
      final topics = await TopicHistoryRepository(db).getAll();
      expect(topics.map((t) => '${t.areaId}: ${t.title}'),
          ['prace: Práce softwarového inženýra', 'cestovani: Výlet vlakem do Brna']);
      final session = await repo.getSession(s);
      expect(topics.first.discussedAt, session!.startedAt);

      // 1. Session summary & fluency updated
      final sessions = await repo.watchAllSessions().first;
      expect(sessions.first.topicSummary, 'Práce a každodenní rutina');
      expect(sessions.first.fluencyScore, 0.85);
      expect(sessions.first.totalErrors, 1);

      // 2. Krátká lekce (pár vět) o úrovni nic neříká, profil ji nemění
      final profile = await profileRepo.getUserProfile();
      expect(profile?.targetLevel, isNot('B2'));
      expect(sessions.first.estimatedLevel, isNull);

      // 3. Memory briefing updated with tutorFeedback appended
      expect(profile?.memoryBriefing?.contains('Student byl velmi komunikativní'), true);
      expect(profile?.memoryBriefing?.contains('KRITICKÁ SEBE-REFLEXE'), true);
      expect(profile?.memoryBriefing?.contains('Mluv trochu pomaleji.'), true);

      // 4. Zvládnutá chyba č. 1 z profilu zmizela, číslo mimo seznam se přeskočilo
      final analysisPrompt = verify(() => mockGemini.sendMessage(
            any(),
            responseSchema: any(named: 'responseSchema'),
            systemPrompt: captureAny(named: 'systemPrompt'),
          )).captured.single as String;
      expect(analysisPrompt, contains('1. Past simple errors\n2. Articles a/the'));
      final List<dynamic> recurring = jsonDecode(profile!.recurringErrors);
      expect(recurring.contains('Articles a/the'), true);
      expect(recurring.any((e) => e.toString().toLowerCase().contains('past simple')), false);

      // 5. Vocabulary updated
      final List<dynamic> vocab = jsonDecode(profile.vocabulary);
      expect(vocab.contains('engineer'), true);
      expect(vocab.contains('espresso'), true);

      // 6. User facts updated
      final facts = await profileRepo.getUserFacts();
      expect(facts.contains('Pracuje jako softwarový inženýr'), true);
      expect(facts.contains('Rád pije espresso'), true);

      // 7. Flashcard created with Czech prompt on front and English on back
      final cards = await flashcardRepo.getAllFlashcards();
      expect(cards.length, 1);
      expect(cards.first.frontText, 'pracovat jako');
      expect(cards.first.backText, 'work as');
      expect(cards.first.sourceSentence, 'I have been working as a software engineer for 5 years.');
      expect(cards.first.errorType, 'grammar');

      // 8. ScenarioPlanner and TopicPreparation triggered
      verify(() => mockScenarioPlanner.planScenarios()).called(1);
      expect(fakeTopicAgent.prepareAfterLessonCalls, 1);
    });

    test('an older lesson analyzed again does not resolve errors from newer lessons', () async {
      final older = (await repo.startNewSession()).getOrThrow();
      await repo.addTranscript(sessionId: older, speaker: 'user', content: 'It depends on the weather.');
      await repo.addTranscript(sessionId: older, speaker: 'user', content: 'I like it.');
      final newer = (await repo.startNewSession()).getOrThrow();
      await repo.addTranscript(sessionId: newer, speaker: 'user', content: 'It depend to signal.');
      await profileRepo.updateUserMemory('Init');
      await profileRepo.updateUserRecurringErrors(['depend to → depend on']);

      when(() => mockGemini.sendMessage(
        any(),
        responseSchema: any(named: 'responseSchema'),
        systemPrompt: any(named: 'systemPrompt'),
      )).thenAnswer((_) async => jsonEncode({
            'topicSummary': 'Počasí',
            'fluencyScore': 0.7,
            'resolvedErrors': [1],
            'errors': [],
          }));

      expect(await container.read(memoryManagerAgentProvider).analyzeSession(older), isTrue);

      expect((await profileRepo.getUserProfile())!.recurringErrorsList, ['depend to → depend on']);
    });

    test('a long briefing keeps its beginning and the tutor critique has its own limit', () async {
      final s = (await repo.startNewSession()).getOrThrow();
      await repo.addTranscript(sessionId: s, speaker: 'user', content: 'First line');
      await repo.addTranscript(sessionId: s, speaker: 'user', content: 'Second line');

      // Dřív se nechávalo posledních 600 znaků: slabiny a téma na příště zmizely
      // a z paměti zbyla hlavně kritika tutora
      final longBriefing = 'Slabiny: minulý čas. ${'Další doporučení pro příště. ' * 30}';
      final mockJson = jsonEncode({
        "topicSummary": "Long briefing test",
        "fluencyScore": 0.7,
        "estimatedLevel": "B1",
        "totalErrors": 0,
        "briefing": longBriefing,
        "tutorFeedback": 'Neopravuj drobnosti. ' * 30,
        "resolvedErrors": [],
        "vocabulary": [],
        "newLearnedUserFacts": [],
        "errors": []
      });

      when(() => mockGemini.sendMessage(
        any(),
        responseSchema: any(named: 'responseSchema'),
        systemPrompt: any(named: 'systemPrompt'),
      )).thenAnswer((_) async => mockJson);

      final agent = container.read(memoryManagerAgentProvider);
      await agent.analyzeSession(s);

      final profile = await profileRepo.getUserProfile();
      final parts = profile!.memoryBriefing!.split('\n\nKRITICKÁ SEBE-REFLEXE (Self-Correction pro tutora na příště): ');
      expect(parts, hasLength(2));
      expect(parts.first, startsWith('Slabiny: minulý čas.'));
      expect(parts.first, endsWith('příště.'));
      expect(parts.first.length, lessThanOrEqualTo(MemoryManagerAgent.maxBriefingChars));
      expect(parts.last, endsWith('drobnosti.'));
      expect(parts.last.length, lessThanOrEqualTo(MemoryManagerAgent.maxTutorFeedbackChars));
    });

    test('clipBriefing cuts after a sentence, or marks a cut inside one', () {
      expect(MemoryManagerAgent.clipBriefing('Krátké.', 600), 'Krátké.');
      expect(MemoryManagerAgent.clipBriefing('První věta. Druhá dlouhá věta', 20), 'První věta.');
      expect(MemoryManagerAgent.clipBriefing('A' * 30, 10), '${'A' * 10}…');
    });

    test('analyzeSession handles exception in Gemini call gracefully without throwing', () async {
      final s = (await repo.startNewSession()).getOrThrow();
      await repo.addTranscript(sessionId: s, speaker: 'user', content: 'User message 1');
      await repo.addTranscript(sessionId: s, speaker: 'user', content: 'User message 2');

      when(() => mockGemini.sendMessage(
        any(),
        responseSchema: any(named: 'responseSchema'),
        systemPrompt: any(named: 'systemPrompt'),
      )).thenThrow(Exception('API Timeout'));

      final agent = container.read(memoryManagerAgentProvider);
      // Should not throw
      await expectLater(agent.analyzeSession(s), completes);
    });

    test('a repeated analysis replaces the errors and unpractised cards of the previous one', () async {
      final s = (await repo.startNewSession()).getOrThrow();
      await repo.addTranscript(sessionId: s, speaker: 'user', content: 'I goed to the shop.');
      await repo.addTranscript(sessionId: s, speaker: 'user', content: 'Yesterday I see a film.');
      final oldError = (await repo.addErrorLog(
        sessionId: s, errorType: 'grammar', userSaid: 'I goed', correctForm: 'I went', explanation: 'x',
      )).getOrThrow();
      final practisedError = (await repo.addErrorLog(
        sessionId: s, errorType: 'grammar', userSaid: 'I see', correctForm: 'I saw', explanation: 'x',
      )).getOrThrow();
      final unpractised = (await flashcardRepo.addFlashcard(
        errorLogId: oldError, frontText: 'jít', backText: 'go', explanation: 'x',
      )).getOrThrow();
      final practised = (await flashcardRepo.addFlashcard(
        errorLogId: practisedError, frontText: 'vidět', backText: 'see', explanation: 'x',
      )).getOrThrow();
      await flashcardRepo.reviewFlashcard(flashcardId: practised, rating: 3);

      // 9. 11.: druhý rozbor lekce uložil chyby i kartičky podruhé
      final removed = await repo.clearSessionAnalysis(s);

      expect(removed, (errors: 2, cards: 1));
      expect(await repo.getErrorLogs(s), isEmpty);
      final cards = await db.select(db.flashcards).get();
      expect(cards.map((c) => c.id), [practised]);
      expect(cards.single.errorLogId, isNull);
      expect(cards.map((c) => c.id), isNot(contains(unpractised)));
    });

    test('a second analysis of a lesson that is being analyzed waits for the first one', () async {
      final s = (await repo.startNewSession()).getOrThrow();
      await repo.addTranscript(sessionId: s, speaker: 'user', content: 'User message 1');
      await repo.addTranscript(sessionId: s, speaker: 'user', content: 'User message 2');
      final reply = Completer<String>();
      when(() => mockGemini.sendMessage(
        any(),
        responseSchema: any(named: 'responseSchema'),
        systemPrompt: any(named: 'systemPrompt'),
      )).thenAnswer((_) => reply.future);
      final agent = container.read(memoryManagerAgentProvider);

      // 9. 11.: automatické opakování a ruční „Analyzovat“ ve stejnou chvíli
      final first = agent.analyzeSession(s);
      final second = agent.analyzeSession(s);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      reply.completeError(Exception('API Timeout'));

      expect(await first, isFalse);
      expect(await second, isFalse);
      verify(() => mockGemini.sendMessage(
        any(),
        responseSchema: any(named: 'responseSchema'),
        systemPrompt: any(named: 'systemPrompt'),
      )).called(1);
    });

    test('the screen stays on during the analysis, also when it fails', () async {
      final s = (await repo.startNewSession()).getOrThrow();
      await repo.addTranscript(sessionId: s, speaker: 'user', content: 'User message 1');
      await repo.addTranscript(sessionId: s, speaker: 'user', content: 'User message 2');
      when(() => mockGemini.sendMessage(
        any(),
        responseSchema: any(named: 'responseSchema'),
        systemPrompt: any(named: 'systemPrompt'),
      )).thenThrow(const GeminiNetworkException());

      await container.read(memoryManagerAgentProvider).analyzeSession(s);
      expect(wakelock.enabled, ['rozbor lekce $s']);
      expect(wakelock.holders, isEmpty);
    });

    test('an analysis without network waits for a retry, a finished one does not', () async {
      final s = (await repo.startNewSession()).getOrThrow();
      await repo.addTranscript(sessionId: s, speaker: 'user', content: 'User message 1');
      await repo.addTranscript(sessionId: s, speaker: 'user', content: 'User message 2');
      final agent = container.read(memoryManagerAgentProvider);

      // 9. 11.: displej zhasl hned po hovoru a systém aplikaci odpojil od sítě
      when(() => mockGemini.sendMessage(
        any(),
        responseSchema: any(named: 'responseSchema'),
        systemPrompt: any(named: 'systemPrompt'),
      )).thenThrow(const GeminiNetworkException());
      await agent.analyzeSession(s);
      expect(agent.unfinishedAnalyses, [s]);

      when(() => mockGemini.sendMessage(
        any(),
        responseSchema: any(named: 'responseSchema'),
        systemPrompt: any(named: 'systemPrompt'),
      )).thenThrow(Exception('API Timeout'));
      await agent.analyzeSession(s);
      expect(agent.unfinishedAnalyses, isEmpty);
    });

    test('an analysis waiting for the network is remembered when the app is closed in the meantime', () async {
      final s = (await repo.startNewSession()).getOrThrow();
      await repo.addTranscript(sessionId: s, speaker: 'user', content: 'User message 1');
      await repo.addTranscript(sessionId: s, speaker: 'user', content: 'User message 2');
      when(() => mockGemini.sendMessage(
        any(),
        responseSchema: any(named: 'responseSchema'),
        systemPrompt: any(named: 'systemPrompt'),
      )).thenThrow(const GeminiNetworkException());
      await container.read(memoryManagerAgentProvider).analyzeSession(s);

      // Systém aplikaci ukončil: nový agent (nové spuštění) o čekající lekci pořád ví
      final restarted = createContainer();
      addTearDown(restarted.dispose);
      final agent = restarted.read(memoryManagerAgentProvider);
      expect(agent.unfinishedAnalyses, [s]);

      // Povedený rozbor lekci ze seznamu vyřadí natrvalo
      when(() => mockGemini.sendMessage(
        any(),
        responseSchema: any(named: 'responseSchema'),
        systemPrompt: any(named: 'systemPrompt'),
      )).thenAnswer((_) async => jsonEncode({
            'topicSummary': 'Work',
            'fluencyScore': 0.6,
            'totalErrors': 0,
            'errors': [],
          }));
      expect(await agent.analyzeSession(s), isTrue);
      final afterAnalysis = createContainer();
      addTearDown(afterAnalysis.dispose);
      expect(afterAnalysis.read(memoryManagerAgentProvider).unfinishedAnalyses, isEmpty);
    });

    test('a lesson the student left open waits for its analysis even after the app is killed', () async {
      final s = (await repo.startNewSession()).getOrThrow();
      container.read(memoryManagerAgentProvider).analyzeLater(s);

      final restarted = createContainer();
      addTearDown(restarted.dispose);
      expect(restarted.read(memoryManagerAgentProvider).unfinishedAnalyses, [s]);
    });

    test('an analysis that found every model overloaded is tried again later', () async {
      // Lekce 28 (12. 11.): všech pět modelů vrátilo 503 a lekce zůstala bez rozboru
      final s = (await repo.startNewSession()).getOrThrow();
      await repo.addTranscript(sessionId: s, speaker: 'user', content: 'User message 1');
      await repo.addTranscript(sessionId: s, speaker: 'user', content: 'User message 2');
      when(() => mockGemini.sendMessage(
        any(),
        responseSchema: any(named: 'responseSchema'),
        systemPrompt: any(named: 'systemPrompt'),
      )).thenThrow(const GeminiOverloadedException('This model is currently experiencing high demand.'));
      final agent = container.read(memoryManagerAgentProvider);

      expect(await agent.analyzeSession(s), isFalse);

      expect(agent.unfinishedAnalyses, [s]);
    });

    test('an analysis interrupted by closing the app runs again after the next start', () async {
      // Lekce 27 (11. 11.): aplikace skončila osm vteřin po hovoru, uprostřed rozboru,
      // a lekce zůstala bez rozboru
      final s = (await repo.startNewSession()).getOrThrow();
      await repo.addTranscript(sessionId: s, speaker: 'user', content: 'User message 1');
      await repo.addTranscript(sessionId: s, speaker: 'user', content: 'User message 2');
      final reply = Completer<String>();
      when(() => mockGemini.sendMessage(
        any(),
        responseSchema: any(named: 'responseSchema'),
        systemPrompt: any(named: 'systemPrompt'),
      )).thenAnswer((_) => reply.future);

      final agent = container.read(memoryManagerAgentProvider);
      final running = agent.analyzeSession(s);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      // Běžící rozbor se znovu nespouští
      expect(agent.unfinishedAnalyses, isEmpty);

      // Aplikace skončila, než model odpověděl: po dalším spuštění o rozboru ví nový agent
      final restarted = createContainer();
      addTearDown(restarted.dispose);
      expect(restarted.read(memoryManagerAgentProvider).unfinishedAnalyses, [s]);

      // Rozbor, který selhal jinak než na síti, se sám neopakuje
      reply.completeError(Exception('API Timeout'));
      expect(await running, isFalse);
      final afterFailure = createContainer();
      addTearDown(afterFailure.dispose);
      expect(afterFailure.read(memoryManagerAgentProvider).unfinishedAnalyses, isEmpty);
    });

    test('a repeated analysis that fails while it is being saved keeps the previous analysis whole', () async {
      final s = (await repo.startNewSession()).getOrThrow();
      await repo.addTranscript(sessionId: s, speaker: 'user', content: 'I go there yesterday.');
      await repo.addTranscript(sessionId: s, speaker: 'user', content: 'It was nice.');
      final agent = container.read(memoryManagerAgentProvider);

      when(() => mockGemini.sendMessage(
        any(),
        responseSchema: any(named: 'responseSchema'),
        systemPrompt: any(named: 'systemPrompt'),
      )).thenAnswer((_) async => jsonEncode({
            'topicSummary': 'First analysis',
            'fluencyScore': 0.6,
            'totalErrors': 1,
            'errors': [
              {
                'type': 'grammar',
                'userSaid': 'I go there yesterday.',
                'targetWordOrPhrase': 'went there',
                'czechCue': 'šel jsem tam',
                'correctForm': 'I went there yesterday.',
                'explanation': 'Minulý čas.',
              },
            ],
          }));
      expect(await agent.analyzeSession(s), isTrue);
      final errorsBefore = (await repo.getErrorLogs(s)).map((e) => e.id).toList();
      final cardsBefore = (await flashcardRepo.getAllFlashcards()).map((c) => c.id).toList();
      expect(errorsBefore, hasLength(1));
      expect(cardsBefore, hasLength(1));

      // Druhá odpověď má nečekaný tvar (seznam slovíček je text) a zápis na ní spadne.
      // Dřív už byl v tu chvíli předchozí rozbor smazaný.
      when(() => mockGemini.sendMessage(
        any(),
        responseSchema: any(named: 'responseSchema'),
        systemPrompt: any(named: 'systemPrompt'),
      )).thenAnswer((_) async => jsonEncode({
            'topicSummary': 'Second analysis',
            'fluencyScore': 0.9,
            'totalErrors': 0,
            'errors': [],
            'vocabulary': 'not a list',
          }));
      expect(await agent.analyzeSession(s), isFalse);

      expect((await repo.getErrorLogs(s)).map((e) => e.id), errorsBefore);
      expect((await flashcardRepo.getAllFlashcards()).map((c) => c.id), cardsBefore);
      final session = (await db.select(db.sessions).get()).singleWhere((row) => row.id == s);
      expect(session.topicSummary, 'First analysis');
    });

    test('analyzeSession creates atomic flashcard and filters out leaked tutor messages', () async {
      final s = (await repo.startNewSession()).getOrThrow();
      await repo.addTranscript(sessionId: s, speaker: 'tutor', content: 'What do you like doing in your free time?');
      await repo.addTranscript(sessionId: s, speaker: 'user', content: 'Running cleans my head.');
      await repo.addTranscript(sessionId: s, speaker: 'tutor', content: 'Zkus se prosím soustředit na naši anglickou konverzaci...');
      await repo.addTranscript(sessionId: s, speaker: 'user', content: 'Sorry, I got distracted.');

      final mockJson = jsonEncode({
        "topicSummary": "Běhání a konverzace",
        "fluencyScore": 0.8,
        "estimatedLevel": "B1",
        "totalErrors": 2,
        "briefing": "Zaměř se na idiomy",
        "resolvedErrors": [],
        "vocabulary": [],
        "newLearnedUserFacts": [],
        "errors": [
          // 1. Platná chyba s atomickou kartičkou
          {
            "type": "vocabulary",
            "userSaid": "Running cleans my head.",
            "targetWordOrPhrase": "clear one's head",
            "czechCue": "vyčistit si hlavu",
            "correctForm": "Running clears my head.",
            "explanation": "Správný anglický idiom je 'clear one's head', nikoliv 'clean'.",
            "czechTranslation": "vyčistit si hlavu"
          },
          // 2. Halucinace / leak tutorovy instrukce (musí být odfiltrována!)
          {
            "type": "grammar",
            "userSaid": "Zkus se prosím soustředit na naši anglickou konverzaci a nepřepínej do překládání úkolů.",
            "targetWordOrPhrase": "was at my father's house",
            "czechCue": "byl jsem u táty",
            "correctForm": "was at my father's house",
            "explanation": "Chyba",
            "czechTranslation": "byl jsem u táty"
          }
        ]
      });

      when(() => mockGemini.sendMessage(
        any(),
        responseSchema: any(named: 'responseSchema'),
        systemPrompt: any(named: 'systemPrompt'),
      )).thenAnswer((_) async => mockJson);

      final agent = container.read(memoryManagerAgentProvider);
      await agent.analyzeSession(s);

      final flashcards = await flashcardRepo.getAllFlashcards();
      // Musí být vytvořena pouze 1 kartička (leak tutorovy zprávy byl zahozen)
      expect(flashcards.length, 1);
      final card = flashcards.first;
      expect(card.frontText, 'vyčistit si hlavu');
      expect(card.backText, 'clear one\'s head');
      expect(card.sourceSentence, 'Running clears my head.');
      expect(card.explanation.contains("clear one's head"), true);
    });

    test('the level in the profile is the most common estimate of the last lessons', () {
      expect(MemoryManagerAgent.stableLevel(const []), isNull);
      expect(MemoryManagerAgent.stableLevel(['A2', 'B1', 'B1', 'A2', 'B1']), 'B1');
      // Při shodě platí novější odhad
      expect(MemoryManagerAgent.stableLevel(['A2', 'B1']), 'A2');
      expect(MemoryManagerAgent.countWords("I don't know, uh, třeba zítra."), 6);
    });

    test('the analysis stores the error category, the level and the words of the lesson', () async {
      // Dvě dřívější lekce s odhadem B1: jedna lekce s A2 úroveň v profilu nezmění.
      // Lekce s A1 a 40 slovy (skoro jen opakování) se nepočítá.
      for (final (level, words) in [('B1', 300), ('B1', 250), ('A1', 40)]) {
        final old = (await repo.startNewSession()).getOrThrow();
        await repo.updateSessionAnalysis(
            sessionId: old, topicSummary: 'Dřív', fluencyScore: 0.6, totalErrors: 0, estimatedLevel: level);
        await repo.updateSessionWordCounts(sessionId: old, studentWords: words, tutorWords: 200);
      }
      final s = (await repo.startNewSession()).getOrThrow();
      await repo.addTranscript(sessionId: s, speaker: 'tutor', content: 'What did you do yesterday at work?');
      await repo.addTranscript(sessionId: s, speaker: 'user', content: 'Yesterday I go to work.');
      await repo.addTranscript(sessionId: s, speaker: 'user', content: 'I fix bug.');
      // Úroveň se odhaduje jen z lekce, kde student řekl aspoň 150 slov
      await repo.addTranscript(
          sessionId: s, speaker: 'user', content: List.filled(30, 'I worked on my app.').join(' '));

      final mockJson = jsonEncode({
        'topicSummary': 'Práce',
        'fluencyScore': 0.5,
        'estimatedLevel': 'A2',
        'levelDetail': 'A2+',
        'levelReason': 'Mluví srozumitelně, ale chybuje v minulém čase.',
        'totalErrors': 1,
        'briefing': '',
        'resolvedErrors': [],
        'vocabulary': [],
        'newLearnedUserFacts': [],
        'errors': [
          {
            'type': 'grammar',
            'category': 'tense',
            'userSaid': 'Yesterday I go to work.',
            'targetWordOrPhrase': 'went to work',
            'czechCue': 'šel jsem do práce',
            'correctForm': 'Yesterday I went to work.',
            'explanation': 'Minulý čas',
            'czechTranslation': 'šel jsem do práce',
          },
        ],
      });
      String? prompt;
      when(() => mockGemini.sendMessage(
            any(),
            responseSchema: any(named: 'responseSchema'),
            systemPrompt: any(named: 'systemPrompt'),
          )).thenAnswer((invocation) async {
        prompt = invocation.namedArguments[#systemPrompt] as String;
        return mockJson;
      });

      await container.read(memoryManagerAgentProvider).analyzeSession(s);

      final session = (await repo.watchAllSessions().first).firstWhere((x) => x.id == s);
      expect(session.estimatedLevel, 'A2');
      expect(session.levelDetail, 'A2+');
      expect(session.levelReason, 'Mluví srozumitelně, ale chybuje v minulém čase.');
      expect(session.totalUserUtterances, 3);
      expect(session.studentWords, 158);
      expect(session.tutorWords, 7);
      expect((await profileRepo.getUserProfile())?.targetLevel, 'B1');
      expect((await repo.getErrorLogs(s)).single.category, 'tense');
      expect(prompt, contains('student řekl 96 % slov'));
    });

    test('one lesson makes at most six cards and none from a whole sentence', () async {
      final s = (await repo.startNewSession()).getOrThrow();
      await repo.addTranscript(sessionId: s, speaker: 'user', content: 'First line');
      await repo.addTranscript(sessionId: s, speaker: 'user', content: 'Second line');

      Map<String, String> error(String target) => {
            'type': 'vocabulary',
            'userSaid': 'Jak se řekne $target?',
            'targetWordOrPhrase': target,
            'czechCue': 'cz $target',
            'correctForm': 'I said $target.',
            'explanation': 'Výraz z hovoru',
            'czechTranslation': 'cz $target',
          };
      final mockJson = jsonEncode({
        'topicSummary': 'Strop kartiček',
        'fluencyScore': 0.7,
        'estimatedLevel': 'B1',
        'totalErrors': 8,
        'briefing': '',
        'resolvedErrors': [],
        'vocabulary': [],
        'newLearnedUserFacts': [],
        'errors': [
          error('mashed potatoes'),
          // Celá věta místo výrazu: kartička nevznikne, chyba se ale zapíše
          error('to start things off what is your very first sentence'),
          for (final word in ['winterize', 'take a sick day', 'at least', 'take place', 'refill', 'harvest'])
            error(word),
        ],
      });
      when(() => mockGemini.sendMessage(
        any(),
        responseSchema: any(named: 'responseSchema'),
        systemPrompt: any(named: 'systemPrompt'),
      )).thenAnswer((_) async => mockJson);

      await container.read(memoryManagerAgentProvider).analyzeSession(s);

      final backs = (await flashcardRepo.getAllFlashcards()).map((c) => c.backText).toSet();
      expect(backs, {'mashed potatoes', 'winterize', 'take a sick day', 'at least', 'take place', 'refill'});
      expect(await repo.watchAllErrorLogs().first, hasLength(8));
    });

    test('a grammar error and a torn-out piece of a sentence are recorded, but make no card', () async {
      // Lekce 49: u kartiček „didn't go“ a „depends on“ student nevěděl, co po něm tutor chce
      final s = (await repo.startNewSession()).getOrThrow();
      await repo.addTranscript(sessionId: s, speaker: 'user', content: 'I go there yesterday.');
      await repo.addTranscript(sessionId: s, speaker: 'user', content: 'It depend on mood.');
      Map<String, String> error(String target, String czech, String correct) => {
            'type': 'grammar',
            'userSaid': 'Wrong: $correct',
            'targetWordOrPhrase': target,
            'czechCue': czech,
            'correctForm': correct,
            'explanation': 'x',
            'czechTranslation': czech,
          };
      when(() => mockGemini.sendMessage(
        any(),
        responseSchema: any(named: 'responseSchema'),
        systemPrompt: any(named: 'systemPrompt'),
      )).thenAnswer((_) async => jsonEncode({
            'topicSummary': 'Kartičky',
            'fluencyScore': 0.7,
            'estimatedLevel': 'B1',
            'totalErrors': 3,
            'briefing': '',
            'resolvedErrors': [],
            'vocabulary': [],
            'newLearnedUserFacts': [],
            'errors': [
              error('', '', 'I went there yesterday.'),
              error("didn't go", 'nešel jsem', "I didn't go to the garden."),
              error('depend on', 'záležet na', 'It depends on my mood.'),
            ],
          }));

      await container.read(memoryManagerAgentProvider).analyzeSession(s);

      final cards = await flashcardRepo.getAllFlashcards();
      expect(cards.map((c) => (c.frontText, c.backText)), [('záležet na', 'depend on')]);
      expect(await repo.getErrorLogs(s), hasLength(3));
    });

    test('analyzeSession skips errors whose transcript STT rendered in a foreign language', () async {
      final s = (await repo.startNewSession()).getOrThrow();
      await repo.addTranscript(sessionId: s, speaker: 'tutor', content: 'How has your week been?');
      await repo.addTranscript(sessionId: s, speaker: 'user', content: '¿Mi semana fue muy buena, y la tuya?');
      await repo.addTranscript(sessionId: s, speaker: 'tutor', content: 'Glad to hear that! What did you do?');
      await repo.addTranscript(sessionId: s, speaker: 'user', content: 'मैंने बहुत काम किया');

      final mockJson = jsonEncode({
        "topicSummary": "Týden",
        "fluencyScore": 0.7,
        "estimatedLevel": "B1",
        "totalErrors": 2,
        "briefing": "",
        "resolvedErrors": [],
        "vocabulary": [],
        "newLearnedUserFacts": [],
        "errors": [
          {
            "type": "vocabulary",
            "userSaid": "¿Mi semana fue muy buena, y la tuya?",
            "targetWordOrPhrase": "my week was great",
            "czechCue": "můj týden byl skvělý",
            "correctForm": "My week was great, and yours?",
            "explanation": "Student přepnul do španělštiny.",
            "czechTranslation": "můj týden byl skvělý"
          },
          {
            "type": "vocabulary",
            "userSaid": "मैंने बहुत काम किया",
            "targetWordOrPhrase": "work a lot",
            "czechCue": "hodně pracovat",
            "correctForm": "I worked a lot.",
            "explanation": "Student přepnul do hindštiny.",
            "czechTranslation": "hodně pracovat"
          }
        ]
      });

      when(() => mockGemini.sendMessage(
        any(),
        responseSchema: any(named: 'responseSchema'),
        systemPrompt: any(named: 'systemPrompt'),
      )).thenAnswer((_) async => mockJson);

      final agent = container.read(memoryManagerAgentProvider);
      await agent.analyzeSession(s);

      expect(await flashcardRepo.getAllFlashcards(), isEmpty);
    });
  });
}

