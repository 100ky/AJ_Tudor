import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/logger.dart';
import '../../services/gemini/translation_service.dart';
import 'phrase_selection.dart';

/// Co se překládá: označený text, zpráva, ze které pochází (null = jen text sám), jestli ji
/// řekl student, a kolikáté slovo zprávy je v textu první.
typedef WordTranslationRequest = ({String text, String? sentence, bool byStudent, int position});

/// Stav překladového okna. Překlad patří vždy k frázi [phrase]: dokud není hotový nebo když
/// se nepovedl, je [translation] null a uložit na kartičku není co.
class WordTranslationState {
  final PhraseSelection phrase;
  final String? translation;

  /// Proč se překlad nepovedl.
  final String? error;

  /// Kartička s touhle frází; null, dokud ji student neuloží.
  final SavedFlashcard? card;

  const WordTranslationState.loading(this.phrase)
      : translation = null,
        error = null,
        card = null;

  const WordTranslationState.failed(this.phrase, String this.error)
      : translation = null,
        card = null;

  const WordTranslationState.translated(this.phrase, String this.translation, {this.card}) : error = null;

  bool get isLoading => translation == null && error == null;
}

/// Překlad označené fráze a její uložení do kartiček v překladovém okně.
class WordTranslationController extends Notifier<WordTranslationState> {
  final WordTranslationRequest _request;

  WordTranslationController(this._request);

  /// Text, podle kterého se překládá.
  String get _sentence {
    final sentence = _request.sentence;
    return sentence == null || sentence.trim().isEmpty ? _request.text : sentence;
  }

  WordTranslationService get _service => ref.read(wordTranslationServiceProvider);

  @override
  WordTranslationState build() {
    final phrase = PhraseSelection.find(_request.text, sentence: _sentence, position: _request.position);
    unawaited(_translate(phrase));
    return WordTranslationState.loading(phrase);
  }

  /// Zkusí překlad znovu (po chybě).
  Future<void> retry() {
    final phrase = state.phrase;
    state = WordTranslationState.loading(phrase);
    return _translate(phrase);
  }

  Future<void> expandLeft() => select(state.phrase.expandLeft());

  Future<void> expandRight() => select(state.phrase.expandRight());

  /// Přepne na frázi [phrase] a přeloží ji. S [save] (výběr slovíčka z věty „pro kartičku“) ji
  /// rovnou uloží. Kartička, kterou student uložil k předchozí frázi, se přesune na novou.
  Future<void> select(PhraseSelection phrase, {bool save = false}) async {
    if (state.isLoading || phrase.text.isEmpty) return;
    if (phrase.text.toLowerCase() == state.phrase.text.toLowerCase()) return;

    final previous = state.card;
    state = WordTranslationState.loading(phrase);
    await _translate(phrase);
    if (!_isCurrent(phrase)) return;

    // Zásada atomických kartiček: celá věta se na kartičku sama neukládá, okno z ní nabídne
    // jednotlivá slovíčka
    if (phrase.isSentence || !(save || previous != null)) return;
    await saveCard();

    // Předchozí kartička zmizí až po uložení nové, aby chyba nebo zavření okna o žádnou nepřipravily
    if (!_isCurrent(phrase) || previous == null || !previous.isNew) return;
    final card = state.card;
    if (card != null && card.id != previous.id) await _service.removeFromFlashcards(previous.id);
  }

  /// Uloží přeloženou frázi do kartiček. Děje se to jen na přání studenta, aby kartičky
  /// nevznikaly z náhodného označení.
  Future<void> saveCard() async {
    final WordTranslationState(:phrase, :translation, :card) = state;
    if (translation == null || card != null) return;

    final result = await _service.saveToFlashcards(
      englishText: phrase.text,
      czechText: translation,
      // Kartička ukazuje svou větu s mezerou. Věta studenta může mít chyby a učil by se je.
      contextSentence: _request.byStudent ? null : _sentence,
    );
    if (_isCurrent(phrase) && result.isSuccess) {
      state = WordTranslationState.translated(phrase, translation, card: result.valueOrNull);
    }
  }

  /// Vrátí uložení zpět. Kartičku, která existovala už dřív, nesmaže: přišel by i postup učení.
  Future<void> undoSave() async {
    final WordTranslationState(:phrase, :translation, :card) = state;
    if (translation == null || card == null || !card.isNew) return;

    final result = await _service.removeFromFlashcards(card.id);
    if (_isCurrent(phrase) && result.isSuccess) {
      state = WordTranslationState.translated(phrase, translation);
    }
  }

  Future<void> _translate(PhraseSelection phrase) async {
    WordTranslationState next;
    try {
      final result = await _service.translate(text: phrase.text, contextSentence: _sentence);
      next = result.fold(
        (translation) => WordTranslationState.translated(phrase, translation),
        (failure) => WordTranslationState.failed(phrase, 'Překlad se nepodařilo načíst. ${failure.message}'),
      );
    } catch (e, stack) {
      L.e('Neočekávaná chyba při překladu', e, stack);
      next = WordTranslationState.failed(phrase, 'Překlad se nepodařilo načíst.');
    }
    if (_isCurrent(phrase)) state = next;
  }

  /// Zda je okno pořád otevřené a pracuje se stejnou frází.
  bool _isCurrent(PhraseSelection phrase) => ref.mounted && identical(state.phrase, phrase);
}

/// Stav překladového okna pro označený text. Zavřením okna zanikne.
final wordTranslationProvider = NotifierProvider.autoDispose
    .family<WordTranslationController, WordTranslationState, WordTranslationRequest>(WordTranslationController.new);
