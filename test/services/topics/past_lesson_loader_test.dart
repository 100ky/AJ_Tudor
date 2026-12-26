import 'package:aj_tudor/services/topics/past_lesson_loader.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('tellingLines', () {
    test('short answers and repeated sentences are left out', () {
      expect(
        tellingLines([
          'Yes.',
          'I like the clever plans.',
          'Okay, thank you.',
          // Student po tutorovi opakuje opravenou větu
          'He was cuddling with me.',
          'he was cuddling with me.',
        ]),
        ['I like the clever plans.', 'He was cuddling with me.'],
      );
    });

    test('when there is too much text the shortest lines drop out and the order stays', () {
      const long = 'We walked ten kilometers in the forest and it was great.';
      const longer = 'Then we went to the castle, but it was closed because of the winter season.';
      const short = 'I like it there.';
      expect(tellingLines([long, short, longer], maxChars: long.length + longer.length), [long, longer]);
    });
  });
}
