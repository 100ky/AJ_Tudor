import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/utils/logger.dart';
import '../../data/data_providers.dart';
import '../../data/database/app_database.dart';
import '../../data/models/chat_message.dart';
import '../../data/models/error_category.dart';
import '../../data/models/progress_trends.dart';
import '../../services/gemini/gemini_batch_client.dart';
import '../../services/gemini/gemini_providers.dart';
import '../../services/prompt/system_prompt_builder.dart';
import '../../services/prompt/task_prompts.dart';
import 'drill_reply.dart';

/// Co dril procvičuje.
class DrillFocus {
  /// Druh chyby (`ErrorCategory.id`), nebo název tématu. Ukládá se k přeloženým větám.
  final String id;

  /// Chyby studenta z hovorů, ze kterých dril vychází, od nejnovější.
  final List<ErrorLog> errors;

  /// Téma si vybral student. Z minula se pak vrací jen věty k němu.
  final bool isTopic;

  const DrillFocus(this.id, {this.errors = const [], this.isTopic = false});

  String get label => labelOf(id);

  static String labelOf(String id) => ErrorCategory.parse(id)?.label ?? id;
}

/// Na co se dril zaměří, když si student téma nevybere: nejčastější gramatický druh chyby
/// v posledních lekcích, stejný jako cíl lekce s kartičkami. Null, dokud žádná chyba není.
final drillFocusProvider = Provider<DrillFocus?>((ref) {
  final errors = ref.watch(allErrorLogsProvider).value ?? const [];
  final sessions = ref.watch(allSessionsProvider).value ?? const [];
  // V posledních lekcích chyba být nemusí (třeba samé lekce s kartičkami), pak rozhodnou všechny
  final category = ProgressTrends.recentGrammarGoal(sessions, errors) ?? ProgressTrends.grammarGoal(errors);
  if (category == null) return null;
  return DrillFocus(category.id, errors: [for (final e in errors) if (e.category == category.id) e]);
});

/// Věta, kterou má student v drilu přeložit.
class DrillItem {
  /// České zadání.
  final String czech;

  /// Co procvičuje, viz [DrillFocus.id].
  final String focus;

  /// Jak dopadl první pokus; null, dokud ji student nepřeložil.
  final bool? correct;

  const DrillItem({required this.czech, required this.focus, this.correct});
}

/// Stav textového gramatického drilu.
class GrammarDrillState {
  final List<ChatMessage> messages;

  /// Všechny věty od začátku drilu. Číslo věty je její pořadí.
  final List<DrillItem> sentences;
  final bool isLoading;

  /// Na poslední dotaz nepřišla odpověď, student ho může poslat znovu.
  final bool canRetry;

  const GrammarDrillState({
    this.messages = const [],
    this.sentences = const [],
    this.isLoading = false,
    this.canRetry = false,
  });

  /// Student přeložil všechny věty a může si říct o další.
  bool get allAnswered => sentences.isNotEmpty && sentences.every((s) => s.correct != null);

  GrammarDrillState copyWith({
    List<ChatMessage>? messages,
    List<DrillItem>? sentences,
    bool? isLoading,
    bool? canRetry,
  }) {
    return GrammarDrillState(
      messages: messages ?? this.messages,
      sentences: sentences ?? this.sentences,
      isLoading: isLoading ?? this.isLoading,
      canRetry: canRetry ?? this.canRetry,
    );
  }
}

/// Gramatický dril: model vysvětlí pravidlo, zadá české věty k překladu a opravuje je.
///
/// Které věty student nezvládl, hlídá aplikace a po pár dnech je vrátí ([drillRepositoryProvider]).
class GrammarDrillController extends Notifier<GrammarDrillState> {
  /// Kolik vět má jedno kolo a kolik z nich se nejvýš vrací z minula.
  static const int sentencesPerRound = 3;
  static const int returningPerRound = 2;

  /// Z kolika posledních chyb z hovorů kola vycházejí, každé z jedné.
  static const int maxErrors = 8;

  /// Kolik vět z minulých drilů dostane model, aby je nezadával znovu.
  static const int maxPastSentences = 30;

  /// Konverzace pro model: skutečná zadání kol a jeho odpovědi ([DrillReply.forModel]).
  /// Nový dril má nový seznam, podle něj se pozná odpověď, která přišla pozdě.
  List<ChatMessage> _conversation = [];

  /// Dotaz, na který zatím nepřišla odpověď. K zadání kola patří i věty z minula.
  ({String prompt, bool newRound, List<DrillItem> returning})? _unanswered;

  /// Zaměření běžícího drilu. Během něj se nemění, i kdyby rozbor lekce mezitím zapsal nové chyby.
  DrillFocus? _focus;

  /// Chyby ze zaměření, ze kterých v tomhle drilu ještě žádné kolo nevycházelo.
  List<ErrorLog> _errorsLeft = [];

  /// Věty z minulých drilů, od nejnovější.
  List<String> _pastSentences = [];

  @override
  GrammarDrillState build() => const GrammarDrillState();

  /// Zda je nastavený API klíč.
  bool get hasApiKey => ref.read(geminiDrillClientProvider) != null;

  /// Spustí nový dril na nejčastější chybu studenta, nebo na téma [topic].
  Future<void> startDrill([String? topic]) async {
    if (state.isLoading || !hasApiKey) return;
    reset();
    final focus = topic != null && topic.isNotEmpty
        ? _setFocus(DrillFocus(topic, isTopic: true))
        : _currentFocus();
    await _startRound(
        focus.isTopic || focus.errors.isEmpty ? 'Procvičit téma: ${focus.label}' : 'Procvičit moje chyby: ${focus.label}');
  }

  /// Zadá další věty ve stejném drilu.
  Future<void> nextRound() async {
    if (state.isLoading || !hasApiKey) return;
    await _startRound('Další věty');
  }

  /// Odešle překlad nebo dotaz studenta a přidá reakci tutora.
  Future<void> send(String text) async {
    if (text.isEmpty || state.isLoading || !hasApiKey) return;
    _showStudentMessage(text);
    // Dotaz, na který odpověď nepřišla, dostane model spolu s touhle zprávou
    final previous = _unanswered;
    await _ask(
      previous == null ? text : '${previous.prompt}\n\n$text',
      newRound: previous?.newRound ?? false,
      returning: previous?.returning ?? const [],
    );
  }

  /// Pošle znovu dotaz, na který nepřišla odpověď.
  Future<void> retry() async {
    final unanswered = _unanswered;
    if (unanswered == null || state.isLoading || !hasApiKey) return;
    // Hlášku o chybě nahradí odpověď
    state = state.copyWith(
      messages: state.messages.sublist(0, state.messages.length - 1),
      isLoading: true,
      canRetry: false,
    );
    await _ask(unanswered.prompt, newRound: unanswered.newRound, returning: unanswered.returning);
  }

  /// Vymaže konverzaci drilu.
  void reset() {
    _conversation = [];
    _unanswered = null;
    _focus = null;
    _pastSentences = [];
    state = const GrammarDrillState();
  }

  Future<void> _startRound(String title) async {
    final conversation = _conversation;
    _showStudentMessage(title);
    final returning = await _loadPastSentences();
    if (!_isCurrent(conversation)) return;

    final error = _errorsLeft.isEmpty ? null : _errorsLeft.removeLast();
    final firstNumber = state.sentences.length + 1;
    await _ask(
      TaskPrompts.drillRound(
        first: conversation.isEmpty,
        newSentences: sentencesPerRound - returning.length,
        error: error == null ? null : '„${error.userSaid}“ → „${error.correctForm}“ (${error.explanation})',
        returning: [for (final (i, item) in returning.indexed) _sentenceLine(firstNumber + i, item)],
      ),
      newRound: true,
      returning: returning,
    );
  }

  /// Načte věty z minulých drilů a vrátí ty, které jsou dnes na řadě. Když se to nepovede,
  /// kolo má jen nové.
  Future<List<DrillItem>> _loadPastSentences() async {
    final focus = _currentFocus();
    final repository = ref.read(drillRepositoryProvider);
    try {
      _pastSentences = await repository.getRecent(limit: maxPastSentences);
      final due = await repository.getDue(limit: returningPerRound, focus: focus.isTopic ? focus.id : null);
      return [for (final sentence in due) DrillItem(czech: sentence.czech, focus: sentence.focus)];
    } catch (e, stack) {
      L.e('Věty z minulého drilu se nenačetly', e, stack);
      return const [];
    }
  }

  /// Pošle modelu [prompt] s celou dosavadní konverzací a ukáže jeho odpověď. V novém kole
  /// ([newRound]) zadá věty [returning] aplikace a přidá k nim ty, které vymyslel model.
  Future<void> _ask(String prompt, {required bool newRound, required List<DrillItem> returning}) async {
    final conversation = _conversation;
    _unanswered = (prompt: prompt, newRound: newRound, returning: returning);
    final focus = _currentFocus();
    final profile = ref.read(userProfileProvider).value;

    var raw = '';
    final DrillReply reply;
    try {
      raw = await ref.read(geminiDrillClientProvider)!.sendMessage(
            prompt,
            history: List.of(conversation),
            systemPrompt: SystemPromptBuilder.buildGrammarDrillPrompt(
              focus: focus.label,
              targetLevel: profile?.targetLevel ?? 'B1',
              sentences: [for (final (i, item) in state.sentences.indexed) _sentenceLine(i + 1, item)],
              pastSentences: [
                for (final czech in _pastSentences)
                  if (state.sentences.every((s) => s.czech != czech)) czech,
              ],
            ),
            responseSchema: SystemPromptBuilder.getDrillReplySchema(),
          );
      reply = DrillReply.parse(raw, newRound: newRound);
    } catch (e) {
      if (_isCurrent(conversation)) _showTutorMessage(_errorText(e, raw), canRetry: true);
      return;
    }
    if (!_isCurrent(conversation)) return;

    _unanswered = null;
    conversation
      ..add(ChatMessage(prompt, isUser: true))
      ..add(ChatMessage(reply.forModel, isUser: false));
    final answered = _applyReply(reply, returning, focus);
    await _saveResults(answered);
  }

  /// Přidá do stavu zprávu tutora, výsledky přeložených vět a nové věty. Vrátí věty, které
  /// student touto zprávou přeložil.
  List<DrillItem> _applyReply(DrillReply reply, List<DrillItem> returning, DrillFocus focus) {
    final before = state.sentences.length;
    final sentences = [...state.sentences];
    final answered = <DrillItem>[];
    reply.results.forEach((number, correct) {
      final index = number - 1;
      // Rozhoduje první pokus: opsaná oprava ještě neznamená, že student větu umí
      if (index < 0 || index >= before || sentences[index].correct != null) return;
      sentences[index] = DrillItem(czech: sentences[index].czech, focus: sentences[index].focus, correct: correct);
      answered.add(sentences[index]);
    });

    sentences.addAll(returning);
    final firstNew = sentences.length;
    for (final czech in reply.newSentences) {
      if (sentences.every((s) => s.czech != czech)) sentences.add(DrillItem(czech: czech, focus: focus.id));
    }
    if (sentences.length > before) {
      L.i('✏️ Dril (${focus.label}): vět z minula ${returning.length}, nových ${sentences.length - firstNew}.');
    }

    String lines(int from, int to) => [for (var i = from; i < to; i++) '${i + 1}. ${sentences[i].czech}'].join('\n');
    final next = sentences.indexWhere((s) => s.correct == null);
    state = state.copyWith(sentences: sentences);
    _showTutorMessage([
      if (reply.text.isNotEmpty) reply.text,
      if (returning.isNotEmpty) 'Přelož znovu věty z minula:\n${lines(before, firstNew)}',
      if (sentences.length > firstNew)
        '${returning.isEmpty ? 'Přelož do angličtiny' : 'A nové'}:\n${lines(firstNew, sentences.length)}',
      // Seznam vět mezitím odjel nahoru, tak ať student ví, co má psát
      if (sentences.length == before && next != -1) 'Na řadě:\n${lines(next, next + 1)}',
    ].join('\n\n'));
    return answered;
  }

  Future<void> _saveResults(List<DrillItem> answered) async {
    final repository = ref.read(drillRepositoryProvider);
    for (final item in answered) {
      final correct = item.correct!;
      L.i('✏️ Dril: „${item.czech}“ ${correct ? 'správně' : 'špatně, vrátí se'}.');
      try {
        await repository.saveResult(czech: item.czech, focus: item.focus, correct: correct);
      } catch (e, stack) {
        L.e('Výsledek věty z drilu se neuložil', e, stack);
      }
    }
  }

  DrillFocus _currentFocus() =>
      _focus ?? _setFocus(ref.read(drillFocusProvider) ?? const DrillFocus('Běžná gramatika'));

  DrillFocus _setFocus(DrillFocus focus) {
    // Náhodné pořadí, ať každý dril nezačíná stejným pravidlem
    _errorsLeft = focus.errors.take(maxErrors).toList()..shuffle();
    return _focus = focus;
  }

  /// Zda dril s touto konverzací pořád běží. Mezitím ho student mohl restartovat.
  bool _isCurrent(List<ChatMessage> conversation) => ref.mounted && identical(conversation, _conversation);

  /// Věta pro model: číslo, zadání, co procvičuje (když něco jiného než dril) a jak dopadla.
  String _sentenceLine(int number, DrillItem item) {
    final notes = [
      if (item.focus != _currentFocus().id) 'procvičuje: ${DrillFocus.labelOf(item.focus)}',
      switch (item.correct) {
        null => 'čeká na překlad',
        true => 'přeložená správně',
        false => 'přeložená špatně',
      },
    ];
    return '$number. ${item.czech} (${notes.join(', ')})';
  }

  static String _errorText(Object error, String raw) => switch (error) {
        GeminiOverloadedException() => 'Všechny modely jsou teď přetížené. Zkus to za chvíli znovu.',
        GeminiNetworkException() => 'Bez připojení k internetu tutor neodpoví.',
        // Hlášku klienta (třeba o neplatném klíči) student uvidí, rozbitý JSON ne
        FormatException() => raw.trimLeft().startsWith('{') ? 'Odpověď tutora se nepodařilo přečíst.' : raw,
        _ => 'Chyba při komunikaci: ${'$error'.replaceFirst('Exception: ', '')}',
      };

  void _showStudentMessage(String text) => state = state.copyWith(
        messages: [...state.messages, ChatMessage(text, isUser: true)],
        isLoading: true,
        canRetry: false,
      );

  void _showTutorMessage(String text, {bool canRetry = false}) => state = state.copyWith(
        messages: [...state.messages, ChatMessage(text, isUser: false)],
        isLoading: false,
        canRetry: canRetry,
      );
}

/// Poskytuje [GrammarDrillController].
final grammarDrillControllerProvider =
    NotifierProvider<GrammarDrillController, GrammarDrillState>(GrammarDrillController.new);
