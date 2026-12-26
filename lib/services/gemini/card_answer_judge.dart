import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config_providers.dart';
import '../../core/gemini_models.dart';
import '../../core/utils/logger.dart';
import '../prompt/task_prompts.dart';
import 'gemini_rest_core.dart';

/// Posudek odpovědi na kartičku, která zní jinak než její rub.
enum CardAnswerVerdict {
  /// Taky správně, jen jinými slovy nebo v jiném tvaru, který se hodí.
  correct,

  /// Správný výraz s chybou: překlep, předložka, člen, čas.
  almost,

  /// Něco jiného.
  wrong,
}

/// Posoudí, jestli je odpověď na kartičku správně, i když zní jinak než její rub.
///
/// Kartička má jedno řešení, správných odpovědí ale bývá víc („enter into a computer“ místo
/// „enter into a PC“) a z podobnosti písmen se to poznat nedá. Rozhoduje
/// [GeminiModels.decision], takže se nečerpají limity modelů pro rozbor lekce a témata.
class CardAnswerJudge {
  static const String _question = 'answer';

  final String? _apiKey;
  final GeminiRestCore _api;

  /// [api] lze v testech nahradit vlastním REST jádrem.
  CardAnswerJudge(this._apiKey, {GeminiRestCore? api})
      : _api = api ??
            GeminiRestCore(
              connectTimeout: const Duration(seconds: 5),
              receiveTimeout: const Duration(seconds: 6),
            );

  /// Posoudí odpověď [answer] na zadání [czech], které má na rubu [english].
  ///
  /// [sentence] je věta s mezerou, kterou student viděl na líci, [explanation] říká, co
  /// kartička procvičuje. Vrátí null, když se posudek nepodařil (bez klíče, bez sítě, chyba
  /// serveru).
  Future<CardAnswerVerdict?> judge({
    required String czech,
    required String english,
    required String answer,
    String? sentence,
    String? explanation,
  }) async {
    final apiKey = _apiKey;
    if (apiKey == null || apiKey.isEmpty || answer.trim().isEmpty) return null;

    try {
      final response = await _api.createDecision(
        apiKey: apiKey,
        body: {
          'model': GeminiModels.decision,
          'input': TaskPrompts.cardAnswerInput(
            czech: czech,
            english: english,
            answer: answer,
            sentence: sentence,
            explanation: explanation,
          ),
          'questions': {
            _question: {
              'type': 'choice',
              'instructions': TaskPrompts.cardAnswerInstructions,
              'criteria': {
                CardAnswerVerdict.correct.name: TaskPrompts.cardAnswerCorrect,
                CardAnswerVerdict.almost.name: TaskPrompts.cardAnswerAlmost,
                CardAnswerVerdict.wrong.name: TaskPrompts.cardAnswerWrong,
              },
            },
          },
        },
      );
      final answers = response?['answers'];
      final decision = answers is Map ? answers[_question] : null;
      final choice = decision is Map ? decision['choice'] : null;
      final verdict = CardAnswerVerdict.values.asNameMap()[choice];
      if (verdict == null) {
        L.w('Posudek odpovědi na kartičku nepřišel: $response');
      } else {
        L.i('⚖️ Kartička „$english“, odpověď „$answer“: ${verdict.name}.');
      }
      return verdict;
    } catch (e) {
      L.w('Odpověď na kartičku se nepodařilo posoudit: $e');
      return null;
    }
  }
}

/// Poskytuje [CardAnswerJudge] s aktuálním API klíčem.
final cardAnswerJudgeProvider =
    Provider<CardAnswerJudge>((ref) => CardAnswerJudge(ref.watch(apiKeyProvider)));
