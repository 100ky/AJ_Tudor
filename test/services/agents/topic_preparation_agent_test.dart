import 'dart:async';
import 'dart:convert';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:aj_tudor/data/database/app_database.dart';
import 'package:aj_tudor/data/repositories/session_repository.dart';
import 'package:aj_tudor/data/repositories/profile_repository.dart';
import 'package:aj_tudor/data/data_providers.dart';
import 'package:aj_tudor/services/gemini/gemini_providers.dart';
import 'package:aj_tudor/services/agents/topic_preparation_agent.dart';
import 'package:aj_tudor/services/gemini/gemini_batch_client.dart';
import 'package:aj_tudor/core/config_providers.dart';
import 'package:aj_tudor/data/repositories/topic_history_repository.dart';
import 'package:aj_tudor/services/topics/news_feed_service.dart';
import 'package:aj_tudor/services/topics/topic_history_backfill.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MockGeminiBatchClient extends Mock implements GeminiBatchClient {}

/// Zprávy bez sítě. Bez [items] hlásí, že se kanály nenačetly.
class _FakeNewsFeed extends NewsFeedService {
  List<NewsItem>? items;

  /// Text článku podle titulku. Ostatní se „nestáhnou“.
  Map<String, String> articles = {};

  @override
  Future<List<NewsItem>> loadRecent() async =>
      items ?? (throw const NewsUnavailableException('Zprávy se nenačetly.'));

  @override
  Future<String?> loadArticle(NewsItem item) async => articles[item.headline];
}

NewsItem _news(String headline) => NewsItem(
      feed: NewsFeedService.feeds.first,
      headline: headline,
      summary: 'Shrnutí: $headline',
      link: 'https://example.com/${Uri.encodeComponent(headline)}',
      publishedAt: DateTime.now().subtract(const Duration(hours: 3)),
    );

void main() {
  late AppDatabase db;
  late SessionRepository repo;
  late ProfileRepository profileRepo;
  late MockGeminiBatchClient mockGemini;
  late MockGeminiBatchClient newsGemini;
  late _FakeNewsFeed newsFeed;
  late SharedPreferences prefs;
  late ProviderContainer container;

  setUp(() async {
    SharedPreferences.setMockInitialValues({TopicHistoryBackfill.doneKey: true});
    prefs = await SharedPreferences.getInstance();
    newsGemini = MockGeminiBatchClient();
    newsFeed = _FakeNewsFeed();
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repo = SessionRepository(db);
    profileRepo = ProfileRepository(db);
    mockGemini = MockGeminiBatchClient();

    container = ProviderContainer(
      overrides: [
        sessionRepositoryProvider.overrideWithValue(repo),
        databaseProvider.overrideWithValue(db),
        geminiBatchClientProvider.overrideWithValue(mockGemini),
        geminiBackgroundClientProvider.overrideWithValue(newsGemini),
        newsFeedServiceProvider.overrideWithValue(newsFeed),
        sharedPreferencesProvider.overrideWithValue(prefs),
      ],
    );
  });

  /// [gemini] odpoví tím, co vrátí [answer] pro daný systémový prompt.
  void answerWith(
    MockGeminiBatchClient gemini,
    FutureOr<Map<String, Object?>> Function(String systemPrompt) answer,
  ) {
    when(() => gemini.sendMessage(
          any(),
          responseSchema: any(named: 'responseSchema'),
          systemPrompt: any(named: 'systemPrompt'),
        )).thenAnswer((invocation) async =>
        jsonEncode(await answer(invocation.namedArguments[const Symbol('systemPrompt')] as String)));
  }

  bool isWildcard(String prompt) => prompt.contains('Divokou kartu');

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  group('TopicPreparationAgent Tests', () {
    test('loads existing preparedTopic from database on build', () async {
      final initialTopic = PreparedTopic(
        title: 'Cestování po Skotsku',
        openerEn: 'Have you ever visited Scotland?',
        rationale: 'Zájem o přírodu',
        preparedAt: DateTime.now(),
      );
      await profileRepo.updateUserMemory('Init');
      await profileRepo.savePreparedTopic(jsonEncode(initialTopic.toJson()));

      // Read the provider and wait for the initial async microtask to complete
      container.read(topicPreparationAgentProvider.notifier);
      await Future.delayed(const Duration(milliseconds: 50));

      final state = container.read(topicPreparationAgentProvider);
      expect(state.topic, isNotNull);
      expect(state.topic?.title, 'Cestování po Skotsku');
      expect(state.topic?.openerEn, 'Have you ever visited Scotland?');
    });

    test('nothing is prepared without an API key', () async {
      final containerNoKey = ProviderContainer(
        overrides: [
          sessionRepositoryProvider.overrideWithValue(repo),
          databaseProvider.overrideWithValue(db),
          geminiBatchClientProvider.overrideWithValue(null),
        ],
      );
      addTearDown(containerNoKey.dispose);

      await containerNoKey.read(topicPreparationAgentProvider.notifier).prepareTopics();

      final state = containerNoKey.read(topicPreparationAgentProvider);
      expect(state.topic, isNull);
      expect(state.errors, isEmpty);
    });

    test('the start offers one topic from the past, one random and one from the news', () async {
      await profileRepo.updateUserMemory('Init');
      newsFeed.items = [_news('Escaped tiger'), _news('Tiny tree')];
      answerWith(
        mockGemini,
        (prompt) => isWildcard(prompt)
            ? {'topicTitle': 'Stroj času', 'openerEn': 'Past or future?', 'rationale': 'Divoká karta.'}
            : {'topicTitle': 'Králík Dobas', 'openerEn': 'How is Dobas?', 'rationale': 'Návrat.', 'areaId': 'zvirata'},
      );
      late String newsPrompt;
      answerWith(newsGemini, (prompt) {
        newsPrompt = prompt;
        return {'newsNumber': 2, 'topicTitle': 'Zpráva dne', 'openerEn': 'Have you heard?', 'areaId': 'zvirata'};
      });

      await container.read(topicPreparationAgentProvider.notifier).prepareTopics();

      final state = container.read(topicPreparationAgentProvider);
      expect(state.isLoading, isFalse);
      expect(state.topics.map((kind, topic) => MapEntry(kind, topic.title)), {
        TopicKind.past: 'Králík Dobas',
        TopicKind.random: 'Stroj času',
        TopicKind.news: 'Zpráva dne',
      });
      expect(state.topic?.kind, TopicKind.past);
      // Tutor dostane zprávu z kanálu pod vybraným číslem, ne převyprávění od modelu
      final secondHeadline = RegExp(r'^2\. \[.+?\] (.+?) \|', multiLine: true).firstMatch(newsPrompt)!.group(1);
      expect(state.topics[TopicKind.news]?.news?.headline, secondHeadline);
      expect(state.topics[TopicKind.news]?.news?.summary, 'Shrnutí: $secondHeadline');

      final stored = TopicSelection.decode(await profileRepo.getPreparedTopic());
      expect(stored.topics.keys, unorderedEquals(TopicKind.values));
    });

    test('fresh topics stay and only old or missing ones are prepared', () async {
      PreparedTopic topic(TopicKind kind, String title, Duration age) => PreparedTopic(
            kind: kind,
            title: title,
            openerEn: 'Opener?',
            rationale: '',
            preparedAt: DateTime.now().subtract(age),
          );
      await profileRepo.updateUserMemory('Init');
      await profileRepo.savePreparedTopic(TopicSelection(topics: {
        TopicKind.past: topic(TopicKind.past, 'Kavárny v Praze', const Duration(hours: 2)),
        TopicKind.random: topic(TopicKind.random, 'Stroj času', const Duration(days: 2)),
        TopicKind.news: topic(TopicKind.news, 'Včerejší zpráva', const Duration(hours: 20)),
      }).encode()!);
      newsFeed.items = [_news('Tiny tree')];
      answerWith(newsGemini, (_) => {'newsNumber': 1, 'topicTitle': 'Stromek', 'openerEn': 'Have you heard?'});

      await container.read(topicPreparationAgentProvider.notifier).prepareTopics();

      verifyNever(() => mockGemini.sendMessage(
        any(),
        responseSchema: any(named: 'responseSchema'),
        systemPrompt: any(named: 'systemPrompt'),
      ));
      final topics = container.read(topicPreparationAgentProvider).topics;
      expect(topics[TopicKind.past]?.title, 'Kavárny v Praze');
      expect(topics[TopicKind.random]?.title, 'Stroj času');
      expect(topics[TopicKind.news]?.title, 'Stromek');
    });

    test('after a lesson the past and the used topic are new, the unused one stays', () async {
      await profileRepo.updateUserMemory('Init');
      newsFeed.items = [_news('Tiny tree'), _news('Escaped tiger')];
      var past = 0, random = 0, news = 0;
      answerWith(
        mockGemini,
        (prompt) => isWildcard(prompt)
            ? {'topicTitle': 'Náhodné ${++random}', 'openerEn': 'Opener?'}
            : {'topicTitle': 'Z minula ${++past}', 'openerEn': 'Opener?'},
      );
      answerWith(newsGemini, (_) => {'newsNumber': 1, 'topicTitle': 'Zpráva ${++news}', 'openerEn': 'Opener?'});
      final notifier = container.read(topicPreparationAgentProvider.notifier);
      await notifier.prepareTopics();
      await notifier.selectTopic(TopicKind.news);

      await notifier.consumeTopic('Zpráva 1');
      expect(container.read(topicPreparationAgentProvider).topic?.title, 'Z minula 1');
      // Náhrada je hned, na rozbor lekce se nečeká: po lekci 48 selhal a zpráva chyběla
      expect(container.read(topicPreparationAgentProvider).topics[TopicKind.news]?.title, 'Zpráva 2');
      await notifier.prepareAfterLesson();

      final topics = container.read(topicPreparationAgentProvider).topics;
      expect(topics.values.map((t) => t.title), unorderedEquals(['Z minula 2', 'Náhodné 1', 'Zpráva 2']));
    });

    test('a past topic prepared before the lesson ended is replaced by a new one', () async {
      await profileRepo.updateUserMemory('Init');
      newsFeed.items = const [];
      final beforeLesson = Completer<Map<String, Object?>>();
      var past = 0;
      answerWith(mockGemini, (prompt) {
        if (isWildcard(prompt)) return {'topicTitle': 'Náhodné', 'openerEn': 'Opener?'};
        return ++past == 1 ? beforeLesson.future : {'topicTitle': 'Po lekci', 'openerEn': 'Opener?'};
      });
      final notifier = container.read(topicPreparationAgentProvider.notifier);

      final start = notifier.prepareTopics();
      await Future.delayed(const Duration(milliseconds: 50));
      final afterLesson = notifier.prepareAfterLesson();
      beforeLesson.complete({'topicTitle': 'Před lekcí', 'openerEn': 'Opener?'});
      await Future.wait([start, afterLesson]);

      expect(past, 2);
      expect(container.read(topicPreparationAgentProvider).topic?.title, 'Po lekci');
    });

    test('the tutor gets the article of the chosen story and without it at least the summary', () async {
      await profileRepo.updateUserMemory('Init');
      newsFeed
        ..items = [_news('Tiny tree')]
        ..articles = {'Tiny tree': 'Whole article'};
      answerWith(newsGemini, (_) => {'newsNumber': 1, 'topicTitle': 'Stromek', 'openerEn': 'Opener?'});
      final notifier = container.read(topicPreparationAgentProvider.notifier);

      await notifier.refreshTopic(TopicKind.news);
      expect(container.read(topicPreparationAgentProvider).topic?.news?.article, 'Whole article');

      newsFeed.items = [_news('Escaped tiger')];
      await notifier.refreshTopic(TopicKind.news);
      final news = container.read(topicPreparationAgentProvider).topic?.news;
      expect(news?.summary, 'Shrnutí: Escaped tiger');
      expect(news?.article, isNull);
    });

    test('a story offered once does not come back', () async {
      await profileRepo.updateUserMemory('Init');
      newsFeed.items = [_news('Tiny tree'), _news('Escaped tiger')];
      final prompts = <String>[];
      answerWith(newsGemini, (prompt) {
        prompts.add(prompt);
        return {'newsNumber': 1, 'topicTitle': 'Zpráva ${prompts.length}', 'openerEn': 'Opener?', 'areaId': 'veda'};
      });
      final notifier = container.read(topicPreparationAgentProvider.notifier);

      await notifier.refreshTopic(TopicKind.news);
      final first = container.read(topicPreparationAgentProvider).topic!.news!.headline;
      await notifier.refreshTopic(TopicKind.news);
      final second = container.read(topicPreparationAgentProvider).topic!.news!.headline;
      await notifier.refreshTopic(TopicKind.news);

      expect({first, second}, {'Tiny tree', 'Escaped tiger'});
      expect(prompts, hasLength(2));
      expect(prompts[0], isNot(contains('UŽ NABÍDNUTÉ ZPRÁVY')));
      expect(prompts[1], contains('UŽ NABÍDNUTÉ ZPRÁVY (od nejnovější):\n- $first'));
      expect(prompts[1], contains('ZAKÁZANÉ OKRUHY (byly minule): Věda, vesmír a budoucnost'));
      final state = container.read(topicPreparationAgentProvider);
      expect(state.topic?.news?.headline, second);
      expect(state.errors[TopicKind.news], 'Žádná nová zpráva, kterou bys ještě neměl v nabídce.');
    });

    test('a number outside the list is refused instead of showing another story', () async {
      await profileRepo.updateUserMemory('Init');
      newsFeed.items = [_news('Tiny tree')];
      answerWith(newsGemini, (_) => {'newsNumber': 7, 'topicTitle': 'Vymyšlená', 'openerEn': 'Opener?'});

      await container.read(topicPreparationAgentProvider.notifier).refreshTopic(TopicKind.news);

      final state = container.read(topicPreparationAgentProvider);
      expect(state.topics[TopicKind.news], isNull);
      expect(state.errors[TopicKind.news], 'Nové téma se nepodařilo připravit.');
      expect(OfferedNews(prefs).entries(), isEmpty);
    });

    test('a story saved before a long break is not offered any more', () async {
      final lastWeek = DateTime.now().subtract(const Duration(days: 6));
      final old = PreparedTopic(
        kind: TopicKind.news,
        title: 'Stará zpráva',
        openerEn: 'Opener?',
        rationale: '',
        preparedAt: lastWeek,
        news: TopicNews(
          headline: 'Old',
          summary: 'Old news',
          source: 'BBC News',
          link: 'https://example.com/old',
          publishedAt: lastWeek,
        ),
      );
      await profileRepo.updateUserMemory('Init');
      await profileRepo.savePreparedTopic(TopicSelection(topics: {TopicKind.news: old}).encode()!);

      container.read(topicPreparationAgentProvider.notifier);
      await Future.delayed(const Duration(milliseconds: 50));

      expect(container.read(topicPreparationAgentProvider).topics, isEmpty);
    });

    test('the chosen topic is saved for the next call and a failed kind does not block the others', () async {
      await profileRepo.updateUserMemory('Init');
      answerWith(
        mockGemini,
        (prompt) => {'topicTitle': isWildcard(prompt) ? 'Stroj času' : 'Dobas', 'openerEn': 'Opener?'},
      );
      final notifier = container.read(topicPreparationAgentProvider.notifier);
      await notifier.prepareTopics();

      await notifier.selectTopic(TopicKind.random);

      final state = container.read(topicPreparationAgentProvider);
      expect(state.topic?.title, 'Stroj času');
      expect(TopicSelection.decode(await profileRepo.getPreparedTopic()).selected?.title, 'Stroj času');
      expect(state.errors, {TopicKind.news: 'Zprávy se nenačetly.'});
    });

    test('a wildcard prompt gets a drawn inspiration area instead of fixed examples', () async {
      // Pevné příklady v promptu („kolonizace Marsu“) model přebíral doslova
      await profileRepo.updateUserMemory('Notes');
      final prompts = <String>[];
      answerWith(mockGemini, (prompt) {
        prompts.add(prompt);
        return {'topicTitle': 'Téma ${prompts.length}', 'openerEn': 'Opener?', 'rationale': 'Divoká karta.'};
      });

      final notifier = container.read(topicPreparationAgentProvider.notifier);
      await notifier.refreshTopic(TopicKind.random);
      await notifier.refreshTopic(TopicKind.random);

      String drawn(String prompt) => RegExp(r'OKRUH PRO TOTO TÉMA \(vylosovaný\): (.+)').firstMatch(prompt)!.group(1)!;
      expect(prompts, hasLength(2));
      expect(prompts.every((p) => isWildcard(p) && !p.contains('Marsu')), isTrue);
      expect(drawn(prompts[1]), isNot(drawn(prompts[0])));
      expect(prompts[1], contains('"Téma 1"'));
      expect(container.read(topicPreparationAgentProvider).topic?.kind, TopicKind.random);
    });

    test('taps while a topic is being prepared do not start another request', () async {
      // 24. 11. se kontrola isLoading dala obejít během doplňování evidence a tři
      // požadavky běžely naráz (dvakrát stejné téma, téma se měnilo samo)
      await profileRepo.updateUserMemory('Notes');
      final answer = Completer<Map<String, Object?>>();
      answerWith(mockGemini, (_) => answer.future);

      final notifier = container.read(topicPreparationAgentProvider.notifier);
      final taps = Future.wait([notifier.refreshTopic(TopicKind.random), notifier.refreshTopic(TopicKind.random)]);
      await Future.delayed(const Duration(milliseconds: 50));
      expect(container.read(topicPreparationAgentProvider).preparing, {TopicKind.random});

      answer.complete({'topicTitle': 'Jediné téma', 'openerEn': 'Opener?', 'rationale': 'Divoká karta.'});
      await taps;

      verify(() => mockGemini.sendMessage(
        any(),
        responseSchema: any(named: 'responseSchema'),
        systemPrompt: any(named: 'systemPrompt'),
      )).called(1);
      expect(container.read(topicPreparationAgentProvider).isLoading, isFalse);
      expect(container.read(topicPreparationAgentProvider).topic?.title, 'Jediné téma');
    });

    test('an overloaded Gemini keeps the current topic and leaves a short note', () async {
      final current = PreparedTopic(
        title: 'Kavárny v Praze',
        openerEn: 'What is your favorite cafe in Prague?',
        rationale: 'Káva',
        preparedAt: DateTime.now(),
      );
      await profileRepo.updateUserMemory('Init');
      await profileRepo.savePreparedTopic(jsonEncode(current.toJson()));
      when(() => mockGemini.sendMessage(
        any(),
        responseSchema: any(named: 'responseSchema'),
        systemPrompt: any(named: 'systemPrompt'),
      )).thenThrow(const GeminiOverloadedException('503'));

      await container.read(topicPreparationAgentProvider.notifier).refreshTopic(TopicKind.past);

      final state = container.read(topicPreparationAgentProvider);
      expect(state.isLoading, isFalse);
      expect(state.topic?.title, 'Kavárny v Praze');
      expect(state.errors[TopicKind.past], 'Nové téma se nepřipravilo, Gemini je teď přetížené. Zkus to za chvíli.');
    });

    test('the past topic bootstraps user facts from transcript history if facts are empty', () async {
      await profileRepo.updateUserMemory('Notes');
      // No user facts yet in profile

      // Insert past session with user messages
      final s = (await repo.startNewSession()).getOrThrow();
      await repo.addTranscript(
        sessionId: s,
        speaker: 'user',
        content: 'I have a golden retriever named Buddy and I love hiking.',
      );

      final factsResponse = jsonEncode({
        "facts": ["Má psa Buddyho", "Rád chodí na túry"]
      });

      final topicResponse = jsonEncode({
        "topicTitle": "Turistika se psem",
        "openerEn": "Where do you like to hike with Buddy?",
        "rationale": "Navazuje na nově zjištěná fakta."
      });

      when(() => mockGemini.sendMessage(
        any(),
        responseSchema: any(named: 'responseSchema'),
        systemPrompt: any(named: 'systemPrompt'),
      )).thenAnswer((invocation) async {
        final prompt = invocation.namedArguments[const Symbol('systemPrompt')] as String?;
        if (prompt != null && prompt.contains('analyzovat zprávy studenta z předchozích rozhovorů')) {
          return factsResponse;
        }
        return topicResponse;
      });

      final notifier = container.read(topicPreparationAgentProvider.notifier);
      await notifier.refreshTopic(TopicKind.past);

      // Verify facts were extracted and saved into profile
      final userFacts = await profileRepo.getUserFacts();
      expect(userFacts.contains('Má psa Buddyho'), true);
      expect(userFacts.contains('Rád chodí na túry'), true);

      // Topic was prepared
      expect(container.read(topicPreparationAgentProvider).topic?.title, 'Turistika se psem');
    });

    test('consumeTopic removes only the topic the call started with', () async {
      final topic = PreparedTopic(
        title: 'Dočasné téma',
        openerEn: 'Temporary topic',
        rationale: 'Test',
        preparedAt: DateTime.now(),
      );
      await profileRepo.updateUserMemory('Init');
      await profileRepo.savePreparedTopic(jsonEncode(topic.toJson()));
      final notifier = container.read(topicPreparationAgentProvider.notifier);

      // Téma z hovoru mezitím nahradilo nové: to ještě nikdo nepoužil
      await notifier.consumeTopic('Téma, které už v nabídce není');
      expect(container.read(topicPreparationAgentProvider).topic?.title, 'Dočasné téma');

      await notifier.consumeTopic('Dočasné téma');
      expect(container.read(topicPreparationAgentProvider).topic, isNull);
      expect(await profileRepo.getPreparedTopic(), isNull);
    });

    /// Lekce před [daysAgo] dny s tématem [title] z oblasti [areaId].
    Future<int> addLesson(String areaId, String title, {required int daysAgo, List<String> said = const []}) async {
      final id = (await repo.startNewSession()).getOrThrow();
      final startedAt = DateTime.now().subtract(Duration(days: daysAgo));
      await (db.update(db.sessions)..where((s) => s.id.equals(id)))
          .write(SessionsCompanion(startedAt: Value(startedAt), topicSummary: Value('Souhrn: $title')));
      for (final line in said) {
        await repo.addTranscript(sessionId: id, speaker: 'user', content: line);
      }
      await TopicHistoryRepository(db)
          .replaceForSession(id, startedAt, [LessonTopic(areaId: areaId, title: title)]);
      return id;
    }

    test('the past topic builds on what the student said in a lesson he can still remember', () async {
      // Model dřív dostal jen oblasti a z nich vznikala obecná témata („Domácí práce a úklid“),
      // která student od náhodných nepoznal
      await profileRepo.updateUserMemory('Notes');
      await addLesson('technologie', 'Stremio doplněk', daysAgo: 1);
      final trip = await addLesson(
        'cestovani',
        'Výlet do Toulovcových Maštalí',
        daysAgo: 9,
        said: ['Yes.', 'We walked ten kilometers in the forest.'],
      );
      late String prompt;
      answerWith(mockGemini, (systemPrompt) {
        prompt = systemPrompt;
        return {'lessonNumber': 1, 'topicTitle': 'Maštale podruhé?', 'openerEn': 'Last week you told me…'};
      });

      await container.read(topicPreparationAgentProvider.notifier).refreshTopic(TopicKind.past);

      expect(prompt, contains('(před 9 dny), mluvili jste o: Výlet do Toulovcových Maštalí'));
      expect(prompt, contains('Souhrn celé lekce: Souhrn: Výlet do Toulovcových Maštalí'));
      expect(prompt, contains('- We walked ten kilometers in the forest.'));
      expect(prompt, isNot(contains('- Yes.')));
      // O včerejším tématu se mluvilo příliš nedávno
      expect(prompt, isNot(contains('Stremio')));
      final topic = container.read(topicPreparationAgentProvider).topic!;
      expect(topic.areaId, 'cestovani');
      expect(topic.lesson?.sessionId, trip);
      expect(topic.caption(DateTime.now()), 'Z minulých lekcí · ${topic.lesson!.day}');
      expect(TopicSelection.decode(await profileRepo.getPreparedTopic()).selected?.lesson?.sessionId, trip);
    });

    test('a lesson number outside the list is refused', () async {
      await profileRepo.updateUserMemory('Notes');
      await addLesson('cestovani', 'Skotsko', daysAgo: 9);
      answerWith(mockGemini, (_) => {'lessonNumber': 5, 'topicTitle': 'Vymyšlené', 'openerEn': 'Opener?'});

      await container.read(topicPreparationAgentProvider.notifier).refreshTopic(TopicKind.past);

      final state = container.read(topicPreparationAgentProvider);
      expect(state.topics[TopicKind.past], isNull);
      expect(state.errors[TopicKind.past], 'Nové téma se nepodařilo připravit.');
    });

    test('another past topic comes from another area and starts over when all were offered', () async {
      await profileRepo.updateUserMemory('Notes');
      await addLesson('cestovani', 'Skotsko', daysAgo: 9);
      await addLesson('sport', 'Lukostřelba', daysAgo: 9);
      final prompts = <String>[];
      answerWith(mockGemini, (prompt) {
        prompts.add(prompt);
        // V první nabídce jsou obě lekce v náhodném pořadí, vybere se Skotsko
        final number = RegExp(r'(\d)\. Lekce z .+ Skotsko').firstMatch(prompt)?.group(1) ?? '1';
        return {
          'lessonNumber': int.parse(number),
          'topicTitle': 'Téma ${prompts.length}',
          'openerEn': 'Opener?',
        };
      });

      final notifier = container.read(topicPreparationAgentProvider.notifier);
      await notifier.refreshTopic(TopicKind.past);
      await notifier.refreshTopic(TopicKind.past);
      await notifier.refreshTopic(TopicKind.past);

      expect(prompts, hasLength(3));
      expect(prompts[1], isNot(contains('Skotsko')));
      expect(prompts[1], contains('mluvili jste o: Lukostřelba'));
      // Obě oblasti už se nabízely: znovu od začátku, jen ne hned ta poslední
      expect(prompts[2], contains('mluvili jste o: Skotsko'));
      expect(prompts[2], isNot(contains('Lukostřelba')));
    });
  });
}
