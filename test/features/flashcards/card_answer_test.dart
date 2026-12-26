import 'package:flutter_test/flutter_test.dart';
import 'package:aj_tudor/features/flashcards/card_answer.dart';
import 'package:aj_tudor/features/flashcards/widgets/srs_rating_bar.dart';
import 'package:aj_tudor/services/gemini/card_answer_judge.dart';

void main() {
  group('CardAnswer.evaluate', () {
    AnswerResult result(String text, String expected) => CardAnswer.evaluate(text, expected).result;

    test('the answer from the card is exact and needs no judgement', () {
      expect(result('escape', 'escape'), AnswerResult.exact);
      expect(CardAnswer.evaluate('escape', 'escape').similarity, 1.0);
    });

    test('ignores case, punctuation, extra spaces and curly apostrophes', () {
      final answer = CardAnswer.evaluate('  Clear ONE’S   head! ', "clear one's head");
      expect(answer.result, AnswerResult.exact);
      expect(answer.text, 'Clear ONE’S   head!');
    });

    test('ignores leading "to" of infinitives', () {
      expect(result('to escape', 'escape'), AnswerResult.exact);
      expect(result('escape', 'to escape'), AnswerResult.exact);
    });

    test('a contraction equals the full form', () {
      expect(result('did not relax', "didn't relax"), AnswerResult.exact);
      expect(result("I'm cooking", 'I am cooking'), AnswerResult.exact);
    });

    test('matches the best of variants separated by " / "', () {
      expect(result('run away', 'escape / run away'), AnswerResult.exact);
    });

    test('anything else waits for the judgement, however similar it looks', () {
      final partial = CardAnswer.evaluate('I am very hungry', 'I am really very hungry.');
      expect(partial.result, AnswerResult.judging);
      expect(partial.similarity, greaterThan(0.65));
      expect(partial.similarity, lessThan(0.85));

      // Kartička procvičuje předložku a špatná se liší jediným písmenem
      expect(result('on the pan', 'in the pan'), AnswerResult.judging);

      final other = CardAnswer.evaluate('banana', "clear one's head");
      expect(other.result, AnswerResult.judging);
      expect(other.similarity, lessThan(0.4));
    });

    test('answer without letters is not similar at all', () {
      expect(CardAnswer.evaluate('???', 'escape').similarity, 0.0);
      expect(result('???', 'escape'), AnswerResult.judging);
    });
  });

  group('CardAnswer.judged', () {
    int recommended(CardAnswer answer) => SrsRatingBar.recommendedRating(answer.score);

    test('the judgement decides the result and the recommended rating, not the letters', () {
      final synonym = CardAnswer.evaluate('enter into a computer', 'enter into a PC');
      expect(recommended(synonym), -1, reason: 'dokud posudek nepřijde, nic se nedoporučuje');

      final correct = synonym.judged(CardAnswerVerdict.correct);
      expect(correct.result, AnswerResult.correct);
      expect(correct.label, 'Taky správně');
      expect(correct.text, 'enter into a computer');
      expect(recommended(correct), 2);

      final wrongPreposition = CardAnswer.evaluate('on the pan', 'in the pan');
      expect(recommended(wrongPreposition.judged(CardAnswerVerdict.almost)), 1);
      expect(recommended(wrongPreposition.judged(CardAnswerVerdict.wrong)), 0);
      expect(recommended(CardAnswer.evaluate('in the pan', 'in the pan')), 3);
    });

    test('without a judgement a different expression is not called a mistake', () {
      final synonym = CardAnswer.evaluate('computer', 'PC').judged(null);
      expect(synonym.result, AnswerResult.unverified);
      expect(synonym.label, 'Jinak než na kartičce, ověřit to nejde');
      expect(recommended(synonym), -1);

      final typo = CardAnswer.evaluate('pronuciation', 'pronunciation').judged(null);
      expect(typo.label, 'Skoro stejně jako na kartičce');
      expect(recommended(typo), 3);
    });
  });
}
