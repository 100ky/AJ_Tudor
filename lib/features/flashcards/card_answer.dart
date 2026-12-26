import 'dart:math' as math;

import '../../services/agents/voice_tutor/conversation_cards.dart';
import '../../services/gemini/card_answer_judge.dart';

/// Jak odpověď na kartičku dopadla.
enum AnswerResult {
  /// Shoduje se s rubem kartičky.
  exact,

  /// Zní jinak než rub a čeká na posudek.
  judging,

  /// Podle posudku je taky správně.
  correct,

  /// Podle posudku je v ní chyba.
  almost,

  /// Podle posudku je špatně.
  wrong,

  /// Zní jinak než rub a posoudit ji nešlo (třeba bez připojení).
  unverified,
}

/// Odpověď studenta na kartičku jako text: napsaná, nebo přepis té mluvené.
///
/// Shodu s rubem pozná telefon sám, i bez připojení. Odpověď, která zní jinak, posoudí
/// [CardAnswerJudge]: synonymum má s rubem společných jen pár písmen, a přitom je správně.
class CardAnswer {
  /// Od téhle podobnosti jde nejspíš o překlep nebo vynechané slovo.
  static const double _closeSimilarity = 0.65;

  /// Text, který student napsal nebo řekl.
  final String text;

  /// Podobnost se správným řešením po písmenech (0.0–1.0).
  final double similarity;

  final AnswerResult result;

  const CardAnswer._({required this.text, required this.similarity, required this.result});

  /// Porovná [text] s řešením [expected]. Řešení může mít varianty oddělené „ / “.
  factory CardAnswer.evaluate(String text, String expected) {
    final answer = _normalize(text);
    var best = 0.0;
    for (final variant in [expected, ...expected.split(' / ')]) {
      final target = _normalize(variant);
      if (target.isEmpty || answer.isEmpty) continue;
      best = math.max(best, _similarity(answer, target));
    }
    return CardAnswer._(
      text: text.trim(),
      similarity: best,
      result: best == 1.0 ? AnswerResult.exact : AnswerResult.judging,
    );
  }

  /// Tatáž odpověď s posudkem; [verdict] je null, když se posudek nepodařil.
  CardAnswer judged(CardAnswerVerdict? verdict) => CardAnswer._(
        text: text,
        similarity: similarity,
        result: switch (verdict) {
          CardAnswerVerdict.correct => AnswerResult.correct,
          CardAnswerVerdict.almost => AnswerResult.almost,
          CardAnswerVerdict.wrong => AnswerResult.wrong,
          null => AnswerResult.unverified,
        },
      );

  /// Skóre pro doporučené hodnocení kartičky. Null, když se podle odpovědi doporučit nedá.
  double? get score => switch (result) {
        AnswerResult.exact => 1.0,
        AnswerResult.correct => 0.8,
        AnswerResult.almost => 0.5,
        AnswerResult.wrong => 0.0,
        AnswerResult.judging => null,
        AnswerResult.unverified => similarity >= _closeSimilarity ? similarity : null,
      };

  /// Výsledek slovy pro rub kartičky.
  String get label => switch (result) {
        AnswerResult.exact => 'Přesně',
        AnswerResult.judging => 'Zjišťuji, jestli to jde říct i takhle…',
        AnswerResult.correct => 'Taky správně',
        AnswerResult.almost => 'Skoro správně',
        AnswerResult.wrong => 'Jinak, než mělo být',
        AnswerResult.unverified => similarity >= _closeSimilarity
            ? 'Skoro stejně jako na kartičce'
            : 'Jinak než na kartičce, ověřit to nejde',
      };

  /// Text pro porovnání: rozepsané zkratky (don't = do not), bez interpunkce a bez úvodního
  /// „to“ u sloves.
  static String _normalize(String text) =>
      ConversationCards.normalize(text).replaceFirst(RegExp(r'^to '), '');

  static double _similarity(String a, String b) {
    if (a == b) return 1.0;
    final maxLen = math.max(a.length, b.length);
    return 1.0 - _levenshtein(a, b) / maxLen;
  }

  static int _levenshtein(String a, String b) {
    var previous = List<int>.generate(b.length + 1, (i) => i);
    for (var i = 1; i <= a.length; i++) {
      final current = List<int>.filled(b.length + 1, 0);
      current[0] = i;
      for (var j = 1; j <= b.length; j++) {
        final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
        current[j] = math.min(
          math.min(current[j - 1] + 1, previous[j] + 1),
          previous[j - 1] + cost,
        );
      }
      previous = current;
    }
    return previous[b.length];
  }
}
