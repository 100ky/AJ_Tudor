import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/utils/result.dart';
import '../../data/data_providers.dart';
import '../../data/database/app_database.dart';
import '../../data/models/sentence_highlight.dart';
import '../../services/audio/audio_providers.dart';
import '../../services/gemini/card_answer_judge.dart';
import '../../services/gemini/flashcard_generation_service.dart';
import '../../services/gemini/gemini_batch_client.dart';
import '../../services/gemini/gemini_providers.dart';
import '../../services/gemini/gemini_tts_service.dart';
import '../../services/gemini/pronunciation_service.dart';
import 'answer_recorder.dart';
import 'card_answer.dart';
import 'card_explanation_resolver.dart';
import 'card_front_resolver.dart';

/// Akce cvičebny kartiček: údržba balíčku, hodnocení, mazání, výslovnost a TTS.
class FlashcardsController {
  final Ref _ref;

  FlashcardsController(this._ref);

  /// Aktuální Gemini klient (null bez API klíče).
  GeminiBatchClient? get gemini => _ref.read(geminiBatchClientProvider);

  /// Smaže neplatné kartičky vzniklé z halucinací AI.
  Future<int> cleanupInvalidCards() {
    return _ref.read(flashcardRepositoryProvider).cleanupInvalidFlashcards();
  }

  /// Přeloží stará anglická zadání kartiček do češtiny.
  Future<int> migrateLegacyCards(GeminiBatchClient gemini) {
    return _ref.read(flashcardGenerationServiceProvider).autoMigrateLegacyCardsToCzech(gemini);
  }

  /// Vytvoří kartičky z dosud nezpracovaných chyb ze všech lekcí.
  Future<Result<int>> generateFromErrors() {
    return _ref.read(flashcardGenerationServiceProvider).generateFlashcardsFromErrors(
          // Jeden dotaz na chybu: lepší model má na bezplatném klíči jen 20 dotazů denně
          geminiClient: _ref.read(geminiBackgroundClientProvider),
        );
  }

  /// Uloží hodnocení kartičky (0 = Znovu … 3 = Snadné) a přeplánuje ji.
  Future<void> review(Flashcard card, int rating) {
    return _ref.read(flashcardRepositoryProvider).reviewFlashcard(flashcardId: card.id, rating: rating);
  }

  /// Trvale smaže kartičku.
  Future<void> delete(Flashcard card) {
    return _ref.read(flashcardRepositoryProvider).deleteFlashcard(card.id);
  }

  /// Přehraje rodilou výslovnost [text]u; vrátí false, pokud se nepodařilo.
  Future<bool> speak(String text) => _ref.read(geminiTtsServiceProvider).speak(text);

  /// Vyhodnotí mluvenou odpověď studenta na kartičku [card] se zadáním [prompt].
  ///
  /// Správnou odpověď jinými slovy vrátí v `otherWords` a bez výslovnosti: ta se srovnává
  /// s rubem kartičky, takže by u výrazu, který student neřekl, vyšla špatně.
  Future<({PronunciationAnalysis? pronunciation, CardAnswer? otherWords})> evaluateSpeech({
    required List<int> audio,
    required Flashcard card,
    required String prompt,
  }) async {
    final pronunciation = await _ref.read(pronunciationServiceProvider).evaluateSpokenAnswer(
          audioBytes: audio,
          expectedEnglish: card.backText,
          promptContext: prompt,
        );
    if (pronunciation == null) return (pronunciation: null, otherWords: null);

    final said = await judge(
      CardAnswer.evaluate(pronunciation.transcribedText, card.backText),
      card: card,
      prompt: prompt,
    );
    return said.result == AnswerResult.correct
        ? (pronunciation: null, otherWords: said)
        : (pronunciation: pronunciation, otherWords: null);
  }

  /// Nechá posoudit [answer] na kartičku [card] se zadáním [prompt], když zní jinak než rub.
  Future<CardAnswer> judge(CardAnswer answer, {required Flashcard card, required String prompt}) async {
    if (answer.result != AnswerResult.judging) return answer;
    return answer.judged(await _ref.read(cardAnswerJudgeProvider).judge(
          czech: prompt,
          english: card.backText,
          answer: answer.text,
          sentence: sentenceWithGap(card.sourceSentence, card.backText),
          explanation: CardExplanationResolver.isPlaceholder(card.explanation) ? null : card.explanation,
        ));
  }

  /// Nový nahrávač mluvené odpovědi.
  AnswerRecorder createRecorder() => AnswerRecorder(_ref.read(audioCaptureServiceProvider));

  /// Novy resolver vysvetleni na rubu karticek.
  CardExplanationResolver createExplanationResolver({required void Function() onExplained}) {
    return CardExplanationResolver(
      saveExplanation: (id, text) =>
          _ref.read(flashcardRepositoryProvider).updateFlashcardExplanation(id, text),
      geminiClient: () => gemini,
      onExplained: onExplained,
    );
  }

  /// Nový resolver českých zadání na líci kartiček.
  CardFrontResolver createFrontResolver({required void Function() onTranslated}) {
    return CardFrontResolver(
      saveFront: (id, text) =>
          _ref.read(flashcardRepositoryProvider).updateFlashcardFrontText(id, text),
      geminiClient: () => gemini,
      onTranslated: onTranslated,
    );
  }
}

/// Poskytuje [FlashcardsController].
final flashcardsControllerProvider =
    Provider<FlashcardsController>(FlashcardsController.new);
