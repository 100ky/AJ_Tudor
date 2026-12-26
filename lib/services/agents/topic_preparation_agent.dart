import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config_providers.dart';
import '../../core/utils/logger.dart';
import '../../data/data_providers.dart';
import '../../data/database/app_database.dart';
import '../../data/repositories/profile_repository.dart';
import '../../data/repositories/session_repository.dart';
import 'voice_tutor/conversation_cards.dart';
import 'voice_tutor/due_conversation_cards.dart';
import '../gemini/gemini_batch_client.dart';
import '../gemini/gemini_providers.dart';
import '../prompt/system_prompt_builder.dart';
import '../topics/news_feed_service.dart';
import '../topics/past_lesson_loader.dart';
import '../topics/prepared_topic.dart';
import '../topics/topic_catalog.dart';
import '../topics/topic_history_backfill.dart';
import '../topics/topic_plan_loader.dart';
import '../topics/topic_planner.dart';

export '../topics/prepared_topic.dart';

/// Stav přípravy témat: nabídka před hovorem (jedno téma od každého druhu) a výběr studenta.
class TopicPreparationState {
  final TopicSelection selection;

  /// Druhy, jejichž téma se právě připravuje.
  final Set<TopicKind> preparing;

  /// Proč se téma druhu nepřipravilo (hláška pro obrazovku).
  final Map<TopicKind, String> errors;

  const TopicPreparationState({
    this.selection = const TopicSelection(),
    this.preparing = const {},
    this.errors = const {},
  });

  Map<TopicKind, PreparedTopic> get topics => selection.topics;

  /// Téma, kterým začne příští hovor.
  PreparedTopic? get topic => selection.selected;

  bool get isLoading => preparing.isNotEmpty;

  TopicPreparationState copyWith({
    TopicSelection? selection,
    Set<TopicKind>? preparing,
    Map<TopicKind, String>? errors,
  }) {
    return TopicPreparationState(
      selection: selection ?? this.selection,
      preparing: preparing ?? this.preparing,
      errors: errors ?? this.errors,
    );
  }
}

/// Agent, který připravuje nabídku témat pro příští hovor: jedno podle minulých lekcí, jedno
/// náhodné a jedno z čerstvých zpráv. Probouzí se po startu a po návratu do aplikace a po
/// každé lekci.
class TopicPreparationAgent extends Notifier<TopicPreparationState> {
  final List<String> _recentlyProposedTitles = [];
  final List<String> _recentlyProposedAreaIds = [];
  final Random _random = Random();
  String? _lastWildcardInspiration;

  /// Dokončí se po načtení uložených témat z databáze (viz [build]).
  late Future<void> _storedTopicsLoaded;

  /// Běžící přípravy. Každý druh běží nejvýš jednou: 24. 11. při přetížení Gemini vyrazily
  /// po opakovaném klepnutí tři požadavky naráz a dvakrát vrátily stejné téma.
  final Map<TopicKind, Future<void>> _running = {};

  /// Jak dlouho připravené téma platí. Novinky stárnou, téma z minulých lekcí závisí na tom,
  /// o čem se mluvilo, náhodnému tématu čas nevadí.
  static const Map<TopicKind, Duration> maxAge = {
    TopicKind.past: Duration(hours: 12),
    TopicKind.random: Duration(days: 3),
    TopicKind.news: Duration(hours: 12),
  };

  @override
  TopicPreparationState build() {
    _storedTopicsLoaded = Future.microtask(() async {
      try {
        final user = await ref.read(profileRepositoryProvider).getUserProfile();
        final stored = TopicSelection.decode(user?.preparedTopic);
        final topics = {
          for (final MapEntry(:key, :value) in stored.topics.entries)
            if (!_isOldNews(value)) key: value,
        };
        if (topics.isEmpty || !ref.mounted) return;
        topics.values.forEach(_rememberProposed);
        _setSelection(topics, stored.preferredKind);
      } catch (e) {
        L.w('Chyba při načítání uložených připravených témat: $e');
      }
    });

    return const TopicPreparationState();
  }

  /// Po delší pauze uložená zpráva už není novinka, i kdyby se nová nenačetla.
  static bool _isOldNews(PreparedTopic topic) {
    final news = topic.news;
    return news != null && DateTime.now().difference(news.publishedAt) > NewsFeedService.maxAge * 2;
  }

  /// Doplní nabídku po startu a po návratu do aplikace: připraví témata, která chybí nebo zastarala.
  Future<void> prepareTopics() => _prepareMissing();

  /// Obnoví nabídku po lekci. Téma z minulých lekcí se připraví vždy znovu, protože lekce změnila
  /// evidenci témat. Nepoužité náhodné téma a zpráva zůstávají, dokud platí.
  Future<void> prepareAfterLesson() async {
    _recentlyProposedAreaIds.clear();
    // Rozběhnutá příprava ještě o téhle lekci neví, její téma se proto nahradí novým
    await _running[TopicKind.past];
    if (!ref.mounted) return;
    await _prepareMissing(always: const {TopicKind.past});
  }

  Future<void> _prepareMissing({Set<TopicKind> always = const {}}) async {
    await _storedTopicsLoaded;
    if (!ref.mounted || !_hasApiKey()) return;
    // Evidence témat ze starších lekcí. Spustí se i tehdy, když jsou témata čerstvá,
    // aby byla hotová, až ji plánovač bude potřebovat.
    unawaited(ref.read(topicHistoryBackfillProvider).ensure());

    await Future.wait([
      for (final kind in TopicKind.values)
        if (always.contains(kind) || !_isFresh(kind)) _prepare(kind),
    ]);
  }

  bool _isFresh(TopicKind kind) {
    final topic = state.topics[kind];
    if (topic == null) return false;
    final age = DateTime.now().difference(topic.preparedAt);
    if (age >= maxAge[kind]!) return false;
    L.i('TopicPreparationAgent: ${kind.label}: téma "${topic.title}" je čerstvé (${age.inHours}h staré), nepřeplánovávám.');
    return true;
  }

  bool _hasApiKey() {
    if (ref.read(geminiBatchClientProvider) != null) return true;
    L.i('TopicPreparationAgent: Chybí API klíč, přeskočeno.');
    return false;
  }

  /// Student chce jiné téma druhu [kind]: připraví nové a vybere ho pro příští hovor.
  /// Dosavadní téma zůstává, dokud nové není hotové.
  Future<void> refreshTopic(TopicKind kind) async {
    await selectTopic(kind);
    if (!ref.mounted || !_hasApiKey()) return;
    await _prepare(kind);
  }

  /// Student vybral, kterým tématem začne příští hovor.
  Future<void> selectTopic(TopicKind kind) async {
    await _storedTopicsLoaded;
    if (!ref.mounted) return;
    _setSelection(state.topics, kind);
    await _save();
  }

  void _setSelection(Map<TopicKind, PreparedTopic> topics, TopicKind preferredKind) {
    state = state.copyWith(selection: TopicSelection(topics: topics, preferredKind: preferredKind));
  }

  /// Uloží nabídku i výběr do profilu, odkud si ji při startu hovoru načte tutor.
  Future<void> _save() async {
    final json = state.selection.encode();
    final repo = ref.read(profileRepositoryProvider);
    await (json == null ? repo.clearPreparedTopic() : repo.savePreparedTopic(json));
  }

  Future<void> _prepare(TopicKind kind) => _running[kind] ??= _run(kind).whenComplete(() {
        // Ne jako `=> _running.remove(kind)`: to vrátí tuhle přípravu a whenComplete by čekalo samo na sebe
        _running.remove(kind);
      });

  Future<void> _run(TopicKind kind) async {
    state = state.copyWith(
      preparing: {...state.preparing, kind},
      errors: {...state.errors}..remove(kind),
    );
    L.i('TopicPreparationAgent: Připravuji téma (${kind.label})...');
    try {
      final topic = await switch (kind) {
        TopicKind.past => _preparePast(),
        TopicKind.random => _prepareRandom(),
        TopicKind.news => _prepareNews(),
      };
      if (!ref.mounted) return;
      _rememberProposed(topic);
      _setSelection({...state.topics, kind: topic}, state.selection.preferredKind);
      await _save();
      _logTopic(topic);
    } catch (e, stack) {
      L.e('Chyba při přípravě konverzačního tématu (${kind.label})', e, stack);
      if (!ref.mounted) return;
      state = state.copyWith(errors: {...state.errors, kind: _failureMessage(e)});
    } finally {
      if (ref.mounted) state = state.copyWith(preparing: {...state.preparing}..remove(kind));
    }
  }

  void _rememberProposed(PreparedTopic topic) {
    void remember(List<String> list, String? value) {
      if (value == null || value.isEmpty) return;
      list
        ..remove(value)
        ..add(value);
      if (list.length > 8) list.removeAt(0);
    }

    remember(_recentlyProposedTitles, topic.title);
    // Oblast se střídá jen u tématu z minulých lekcí, ostatní druhy nabídku oblastí nedostávají
    if (topic.kind == TopicKind.past) remember(_recentlyProposedAreaIds, topic.areaId);
  }

  void _logTopic(PreparedTopic topic) {
    final lines = StringBuffer()
      ..writeln('Název: ${topic.title}')
      ..writeln('Opener: ${topic.openerEn}')
      ..writeln('Důvod: ${topic.rationale}');
    final area = TopicCatalog.byId(topic.areaId ?? '');
    if (area != null) lines.writeln('Oblast: ${area.label}');
    final lesson = topic.lesson;
    if (lesson != null) lines.writeln('Lekce: ${lesson.sessionId} (${lesson.day}, ${lesson.topic})');
    final news = topic.news;
    if (news != null) lines.writeln('Zpráva: ${news.headline} (${news.source}, ${news.link})');
    L.block('TOPIC', 'Připravené téma: ${topic.kind.label}', lines.toString());
  }

  /// Krátká hláška pro obrazovku: dosavadní téma zůstává, nové se nepřipravilo.
  static String _failureMessage(Object error) => switch (error) {
        NewsUnavailableException(:final message) => message,
        GeminiOverloadedException() => 'Nové téma se nepřipravilo, Gemini je teď přetížené. Zkus to za chvíli.',
        GeminiNetworkException() => 'Nové téma se nepřipravilo, chybí připojení k internetu.',
        _ => 'Nové téma se nepodařilo připravit.',
      };

  /// Zeptá se modelu na téma a přečte odpověď.
  Future<Map<String, dynamic>> _ask(
    GeminiBatchClient? gemini,
    String request, {
    required String systemPrompt,
    Map<String, dynamic>? schema,
  }) async {
    if (gemini == null) throw StateError('Chybí API klíč');
    final result = await gemini.sendMessage(
      request,
      systemPrompt: systemPrompt,
      responseSchema: schema ?? SystemPromptBuilder.getTopicPreparationResponseSchema(),
    );
    final data = jsonDecode(result) as Map<String, dynamic>;
    if ((data['topicTitle']?.toString() ?? '').isEmpty || (data['openerEn']?.toString() ?? '').isEmpty) {
      throw const FormatException('Odpověď bez názvu tématu nebo úvodu');
    }
    return data;
  }

  /// Náhodné téma (divoká karta): nenavazuje na historii ani na fakta o studentovi.
  Future<PreparedTopic> _prepareRandom() async {
    final profile = await ref.read(profileRepositoryProvider).getUserProfile();
    final avoidTopics = [..._recentlyProposedTitles];
    final avoidText = avoidTopics.isEmpty
        ? ''
        : ' POUZE se vyhni těmto nedávno navrženým tématům: ${avoidTopics.map((t) => '"$t"').join(', ')}.';

    final data = await _ask(
      ref.read(geminiBatchClientProvider),
      'Vygeneruj 1 ZCELA NÁHODNÉ, originální a zábavné konverzační téma (divokou kartu) a úvodní háček. '
      'ZCELA IGNORUJ historii a osobní fakta studenta.$avoidText',
      systemPrompt: SystemPromptBuilder.buildRandomTopicPreparationPrompt(
        targetLevel: profile?.targetLevel ?? 'B1',
        avoidTopics: avoidTopics,
        dueCardsSample: await _sampleDueCardsForTopic(),
        inspiration: _pickWildcardInspiration(),
      ),
    );
    return PreparedTopic(
      kind: TopicKind.random,
      title: data['topicTitle'].toString(),
      openerEn: data['openerEn'].toString(),
      rationale: data['rationale']?.toString() ?? '',
      preparedAt: DateTime.now(),
      targetWordsCz: _parseTargetWords(data),
    );
  }

  /// Téma ze skutečných zpráv z posledních dvou dnů, které student v nabídce ještě neměl.
  Future<PreparedTopic> _prepareNews() async {
    final feeds = ref.read(newsFeedServiceProvider);
    final offered = OfferedNews(ref.read(sharedPreferencesProvider));
    final items = offered.notOffered(await feeds.loadRecent());
    if (items.isEmpty) {
      throw const NewsUnavailableException('Žádná nová zpráva, kterou bys ještě neměl v nabídce.');
    }
    final candidates = NewsFeedService.candidates(items, random: _random);
    final profile = await ref.read(profileRepositoryProvider).getUserProfile();

    final data = await _ask(
      ref.read(geminiBackgroundClientProvider),
      'Vyber 1 zprávu a připrav k ní téma a úvodní háček.',
      systemPrompt: SystemPromptBuilder.buildNewsTopicPreparationPrompt(
        targetLevel: profile?.targetLevel ?? 'B1',
        items: candidates,
        now: DateTime.now(),
        offered: offered.entries(),
        dueCardsSample: await _sampleDueCardsForTopic(),
      ),
      schema: SystemPromptBuilder.getNewsTopicResponseSchema(),
    );
    final number = data['newsNumber'];
    if (number is! int || number < 1 || number > candidates.length) {
      throw FormatException('Neplatné číslo zprávy: $number');
    }
    final item = candidates[number - 1];
    final areaId = TopicCatalog.byId(data['areaId']?.toString() ?? '')?.id;
    await offered.add(item, areaId: areaId);
    return PreparedTopic(
      kind: TopicKind.news,
      title: data['topicTitle'].toString(),
      openerEn: data['openerEn'].toString(),
      rationale: data['rationale']?.toString() ?? '',
      preparedAt: DateTime.now(),
      targetWordsCz: _parseTargetWords(data),
      areaId: areaId,
      news: TopicNews(
        headline: item.headline,
        summary: item.summary,
        source: item.feed.source,
        link: item.link,
        publishedAt: item.publishedAt,
        article: await feeds.loadArticle(item),
      ),
    );
  }

  /// Téma podle minulých lekcí: naváže na konkrétní věc, o které student mluvil.
  Future<PreparedTopic> _preparePast() async {
    // Bez doplněné evidence by plánovač nevěděl, o čem se dřív mluvilo
    await ref.read(topicHistoryBackfillProvider).ensure();
    final sessionRepo = ref.read(sessionRepositoryProvider);
    final profileRepo = ref.read(profileRepositoryProvider);
    final gemini = ref.read(geminiBatchClientProvider);
    final plan = await _planPastTopic();

    var profile = await profileRepo.getUserProfile();
    if (gemini != null && (profile == null || profile.userFacts.isEmpty || profile.userFacts == '[]')) {
      await _bootstrapUserFactsIfEmpty(sessionRepo, profileRepo, gemini);
      profile = await profileRepo.getUserProfile();
    }

    final lessons = await loadPastLessonNotes(ref, plan);
    if (lessons.isNotEmpty) return _prepareFromLesson(lessons, profile);

    final sessions = await sessionRepo.watchAllSessions().first;

    // Získání transkriptů z posledních rozhovorů, aby agent věděl, co se skutečně říkalo
    final recentTranscripts = await sessionRepo.getRecentTranscripts(sessionLimit: 3);
    final recentTranscriptsSnippet = recentTranscripts
        .take(40)
        .map((t) => '${t.speaker == 'user' ? 'Student' : 'Tudor'}: ${t.content}')
        .join('\n');

    // Získání shrnutí posledních témat z historie
    final recentSummaries = sessions
        .take(5)
        .map((s) => s.topicSummary)
        .where((s) => s != null && s.isNotEmpty && s != 'Bez popisu')
        .cast<String>()
        .join('; ');

    final avoidTopics = [..._recentlyProposedTitles];
    final avoidText = avoidTopics.isEmpty
        ? ''
        : ' ZCELA SE VYHNI dříve navrženým tématům: ${avoidTopics.map((t) => '"$t"').join(', ')}.';

    final data = await _ask(
      gemini,
      plan.offers.isNotEmpty
          ? 'Navrhni 1 téma z jedné z nabízených oblastí a úvodní háček.$avoidText'
          : 'Navrhni 1 smysluplné, svěží konverzační téma a úvodní háček, které se neopakuje '
              'a přirozeně zapojí dnešní kartičky nebo novou oblast ze života.$avoidText',
      systemPrompt: SystemPromptBuilder.buildTopicPreparationPrompt(
        targetLevel: profile?.targetLevel ?? 'B1',
        userFacts: profile?.userFacts,
        recentTopics: recentSummaries.isNotEmpty ? recentSummaries : profile?.topicPreferences,
        recentTranscriptsSnippet: recentTranscriptsSnippet,
        memoryBriefing: profile?.memoryBriefing,
        avoidTopics: avoidTopics,
        dueCardsSample: await _sampleDueCardsForTopic(),
        plan: plan,
      ),
    );
    return PreparedTopic(
      title: data['topicTitle'].toString(),
      openerEn: data['openerEn'].toString(),
      rationale: data['rationale']?.toString() ?? '',
      preparedAt: DateTime.now(),
      targetWordsCz: _parseTargetWords(data),
      areaId: _chosenArea(data, plan),
    );
  }

  Future<PreparedTopic> _prepareFromLesson(List<PastLessonNotes> lessons, UserProfile? profile) async {
    final data = await _ask(
      ref.read(geminiBatchClientProvider),
      'Vyber 1 lekci a připrav k ní téma a úvodní háček.',
      systemPrompt: SystemPromptBuilder.buildPastTopicPrompt(
        targetLevel: profile?.targetLevel ?? 'B1',
        lessons: lessons,
        now: DateTime.now(),
        userFacts: profile?.userFacts,
        avoidTopics: _recentlyProposedTitles,
        dueCardsSample: await _sampleDueCardsForTopic(),
      ),
      schema: SystemPromptBuilder.getPastTopicResponseSchema(),
    );
    final number = data['lessonNumber'];
    if (number is! int || number < 1 || number > lessons.length) {
      throw FormatException('Neplatné číslo lekce: $number');
    }
    final chosen = lessons[number - 1];
    return PreparedTopic(
      title: data['topicTitle'].toString(),
      openerEn: data['openerEn'].toString(),
      rationale: data['rationale']?.toString() ?? '',
      preparedAt: DateTime.now(),
      targetWordsCz: _parseTargetWords(data),
      areaId: chosen.areaId,
      lesson: chosen.lesson,
    );
  }

  /// Probrané oblasti k návratu. Nedávno navržené vynechá, aby opakované klepnutí na
  /// „Jiné téma“ střídalo okruhy; když už jiné nezbývají, začne znovu od začátku.
  Future<TopicPlan> _planPastTopic() async {
    final plan = await loadTopicPlan(ref, exclude: {..._recentlyProposedAreaIds}, discussedOnly: true);
    if (_recentlyProposedAreaIds.isEmpty || plan.offers.any((o) => !o.isNew)) return plan;
    _recentlyProposedAreaIds.clear();
    return loadTopicPlan(ref, exclude: {?state.topics[TopicKind.past]?.areaId}, discussedOnly: true);
  }

  /// Vylosuje okruh pro divokou kartu, jiný než minule. Model si sám volil pořád
  /// stejné okruhy a 24. 11. navrhl kolonizaci Marsu dvakrát za sebou.
  String _pickWildcardInspiration() {
    final options = [
      for (final o in SystemPromptBuilder.wildcardInspirations)
        if (o != _lastWildcardInspiration) o,
    ];
    final picked = options[_random.nextInt(options.length)];
    _lastWildcardInspiration = picked;
    return picked;
  }

  /// Zpětně projde zprávy studenta ze všech dosavadních konverzací
  /// a jednorázově naplní paměť "O mně" (mazlíčci, koníčky, profese),
  /// aby se Tudor nemusel ptát na to, co už student dříve zmínil.
  Future<void> _bootstrapUserFactsIfEmpty(SessionRepository sessionRepo,
      ProfileRepository profileRepo, GeminiBatchClient gemini) async {
    try {
      final userTranscripts = await sessionRepo.getAllUserTranscripts(limit: 60);
      if (userTranscripts.isEmpty) return;

      L.i('TopicPreparationAgent: Nalezeno ${userTranscripts.length} starších zpráv studenta. Extrahuji fakta pro "O mně"...');
      final historyText =
          userTranscripts.reversed.map((t) => t.content).join('\n');
      if (historyText.trim().isEmpty) return;

      final prompt =
          SystemPromptBuilder.buildFactExtractionFromHistoryPrompt();
      final response = await gemini.sendMessage(
        'Zde jsou autentické zprávy studenta z předchozích rozhovorů:\n\n$historyText',
        systemPrompt: prompt,
        responseSchema: SystemPromptBuilder.getFactExtractionSchema(),
      );

      final data = jsonDecode(response);
      if (data['facts'] != null && data['facts'] is List) {
        final List<String> extracted = (data['facts'] as List)
            .map((e) => e?.toString() ?? '')
            .where((s) => s.isNotEmpty)
            .toList();
        if (extracted.isNotEmpty) {
          await profileRepo.updateUserFacts(extracted);
          L.i('TopicPreparationAgent: Úspěšně zpětně extrahováno ${extracted.length} faktů do "O mně": $extracted');
        }
      }
    } catch (e) {
      L.w('TopicPreparationAgent: Zpětná extrakce faktů z historie byla přeskočena: $e');
    }
  }

  /// Vybere různorodý vzorek dnešních kartiček, aby příprava témat nebrala stále jen nejstarší.
  Future<List<String>> _sampleDueCardsForTopic() async {
    try {
      final due = await ref.read(flashcardRepositoryProvider).getDueFlashcards();
      final cards = conversationCardsFromDue(due).cards;
      if (cards.isEmpty) return const [];
      final vocab = cards.where((c) => c.kind == CardKind.vocabulary).toList();
      final pool = List<ConversationCard>.from(vocab.length >= 6 ? vocab : cards);
      pool.shuffle(Random());
      return [for (final c in pool.take(6)) '${c.czech} → ${c.english}'];
    } catch (_) {
      return const [];
    }
  }

  /// Oblast připraveného tématu: nabízená oblast, kterou model zvolil, jinak jakákoli
  /// z katalogu; null, když model žádnou nevrátil.
  String? _chosenArea(dynamic data, TopicPlan plan) {
    if (data is! Map) return null;
    final area = TopicCatalog.byId(data['areaId']?.toString() ?? '');
    if (area == null) return null;
    if (plan.offers.isNotEmpty && !plan.offers.any((o) => o.area.id == area.id)) {
      L.w('TopicPreparationAgent: Téma je z oblasti ${area.label}, která nebyla v nabídce.');
    }
    return area.id;
  }

  List<String> _parseTargetWords(dynamic data) {
    if (data is! Map) return const [];
    return (data['targetWordsCz'] as List?)
            ?.map((e) => e.toString().trim())
            .where((s) => s.isNotEmpty)
            .toList() ??
        const <String>[];
  }

  /// Po hovoru vyřadí téma, kterým začal, a hned připraví náhradu. Vybrané je zase téma
  /// podle minulých lekcí, to se připraví znovu až po rozboru ([prepareAfterLesson]).
  ///
  /// [title] je název použitého tématu: když ho mezitím nahradilo nové, zůstane nové v nabídce.
  Future<void> consumeTopic(String title) async {
    await _storedTopicsLoaded;
    if (!ref.mounted) return;
    final used = [
      for (final MapEntry(:key, :value) in state.topics.entries)
        if (value.title == title) key,
    ];
    _setSelection({...state.topics}..removeWhere((kind, _) => used.contains(kind)), TopicKind.past);
    await _save();
    if (!ref.mounted || !_hasApiKey()) return;
    // Na rozbor se nečeká: po lekci 48 selhal bez sítě a zpráva v nabídce chyběla
    await Future.wait([
      for (final kind in used)
        if (kind != TopicKind.past) _prepare(kind),
    ]);
  }
}

/// Globální provider pro [TopicPreparationAgent].
final topicPreparationAgentProvider =
    NotifierProvider<TopicPreparationAgent, TopicPreparationState>(
  TopicPreparationAgent.new,
);
