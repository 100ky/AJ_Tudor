import 'package:flutter_test/flutter_test.dart';
import 'package:aj_tudor/features/flashcards/sentence_highlight.dart';

/// Podtrzene casti vety jako text.
List<String> marked(String sentence, String phrase) => [
      for (final r in highlightRanges(sentence, phrase)) sentence.substring(r.start, r.end),
    ];

void main() {
  group('highlightRanges', () {
    test('finds the whole phrase regardless of case', () {
      expect(marked('Pay attention to the road.', 'pay attention'), ['Pay attention']);
      expect(highlightRanges('Pay attention to the road.', 'pay attention'), [(start: 0, end: 13)]);
    });

    test('finds every occurrence of the phrase', () {
      expect(marked('Go on, go on!', 'go on'), ['Go on', 'go on']);
    });

    test('matches whole words only', () {
      expect(marked('Concatenate the strings.', 'cat'), isEmpty);
      expect(marked('The cars were scared.', 'care'), isEmpty);
    });

    test('recognizes common inflected forms', () {
      expect(marked('She is taking a break.', 'take'), ['taking']);
      expect(marked('He studied all night.', 'study'), ['studied']);
      expect(marked('I was running late.', 'run'), ['running']);
      expect(marked('She cared about it.', 'care'), ['cared']);
    });

    test('falls back to the words of a short phrase and skips tiny words', () {
      expect(marked('She takes good care of it.', 'take care of'), ['takes', 'care']);
    });

    test('accepts both apostrophe styles', () {
      expect(marked('I don’t know.', "don't"), ['don’t']);
    });

    test('a long phrase that is not in the sentence highlights nothing', () {
      expect(marked('I goes to school every day.', 'I go to school every day'), isEmpty);
    });

    test('empty input highlights nothing', () {
      expect(highlightRanges('', 'word'), isEmpty);
      expect(highlightRanges('Some sentence.', '  …  '), isEmpty);
    });

    test('recognizes irregular forms', () {
      expect(marked('Everyone had a crazy day.', 'have a day'), ['had', 'day']);
    });
  });

  group('sentenceWithGap', () {
    test('replaces the expression from the card', () {
      expect(sentenceWithGap('The supervisor transcribed the data from paper to PC.', 'transcribed'),
          'The supervisor _____ the data from paper to PC.');
      expect(sentenceWithGap("I don’t know if it is done.", 'if it is done'), 'I don’t know _____.');
    });

    test('finds the expression in another form', () {
      expect(sentenceWithGap('Today I am working on apps.', 'work on'), 'Today I am _____ apps.');
      expect(sentenceWithGap('Everyone went crazy.', 'go crazy'), 'Everyone _____.');
      expect(sentenceWithGap('Running clears my head.', "clear one's head"), 'Running _____.');
      expect(sentenceWithGap('He escaped the zoo.', 'to escape'), 'He _____ the zoo.');
    });

    test('hides every occurrence, so the sentence does not reveal the answer', () {
      expect(sentenceWithGap('I tried it and tried again.', 'tried'), 'I _____ it and _____ again.');
    });

    test('takes only the sentence with the expression from a longer reply of the tutor', () {
      expect(
        sentenceWithGap(
          'That method is super efficient! After such a week, does cooking help you unwind? Tell me more.',
          'unwind',
        ),
        'After such a week, does cooking help you _____?',
      );
    });

    test('uses the variant that is in the sentence', () {
      expect(sentenceWithGap('Copy the data to a PC.', 'computer / PC'), 'Copy the data to a _____.');
    });

    test('returns nothing when the sentence would not help', () {
      // Původní chybná věta studenta správný výraz neobsahuje
      expect(sentenceWithGap('four times by year', 'four times a year'), isNull);
      // Celá věta je řešení, zbyla by jen mezera
      expect(sentenceWithGap('I tried it.', 'I tried it'), isNull);
      expect(sentenceWithGap('The cars were scared.', 'care'), isNull);
      expect(sentenceWithGap(null, 'care'), isNull);
      expect(sentenceWithGap('', 'care'), isNull);
      expect(sentenceWithGap('Some sentence.', ' / '), isNull);
    });
  });
}
