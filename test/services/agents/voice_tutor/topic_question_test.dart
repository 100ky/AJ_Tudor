import 'package:flutter_test/flutter_test.dart';
import 'package:aj_tudor/services/agents/voice_tutor/topic_question.dart';

void main() {
  // Otázka s rozjezdem je moc dlouhá, druhá je delší, ale srozumitelná
  const long = 'Spot on! Since you prefer avoiding the commercial rush, what kind of relaxing activities '
      'do you like to focus on during your days off instead?';
  const readable = 'Even if you do it at the last minute! Do you still have to wrap everything, or is that part finished too?';

  group('longestQuestionWords', () {
    test('counts only the question, not the sentences around it', () {
      expect(longestQuestionWords(long), 23);
      expect(longestQuestionWords(readable), 13);
    });

    test('takes the longest question of the turn', () {
      expect(longestQuestionWords("It's a relief, isn't it? What did you buy for your family this year?"), 9);
    });

    test('a quoted sentence, a request to repeat and a Czech hint are not questions about the topic', () {
      expect(longestQuestionWords('Zkus to zopakovat: "Do you want to come with us to the cinema tomorrow evening?"'), 0);
      expect(longestQuestionWords('Could you say that again in English, please?'), 0);
      expect(longestQuestionWords('Jak to bude v minulém čase?'), 0);
      expect(longestQuestionWords('See you soon!'), 0);
    });
  });

  group('needsShorterQuestions', () {
    test('only a question over the limit brings the reminder', () {
      expect(needsShorterQuestions(long, targetLevel: 'B1'), isTrue);
      expect(needsShorterQuestions(readable, targetLevel: 'B1'), isFalse);
      final atLimit = '${List.filled(maxQuestionWords, 'word').join(' ')}?';
      expect(needsShorterQuestions(atLimit, targetLevel: 'B1'), isFalse);
      expect(needsShorterQuestions('one $atLimit', targetLevel: 'B1'), isTrue);
    });

    test('B2 has no limit, lower levels do', () {
      expect(needsShorterQuestions(long, targetLevel: 'B2'), isFalse);
      expect(needsShorterQuestions(long, targetLevel: 'a2'), isTrue);
    });
  });
}
