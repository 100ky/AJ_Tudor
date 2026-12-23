import 'package:flutter_test/flutter_test.dart';
import 'package:aj_tudor/features/conversation/phrase_selection.dart';

void main() {
  PhraseSelection find(String phrase, String sentence, {int position = 0}) =>
      PhraseSelection.find(phrase, sentence: sentence, position: position);

  group('PhraseSelection', () {
    test('expands by whole neighbouring words', () {
      final phrase = find('fast', 'the quick fast brown fox');

      expect(phrase.expandRight().text, 'fast brown');
      expect(phrase.expandLeft().text, 'quick fast');
      expect(phrase.expandLeft().expandRight().text, 'quick fast brown');
    });

    test('finds whole words, not letters inside other words', () {
      // Dřív se „is“ našlo uvnitř „This“ a rozšíření doprava dalo „is is“
      expect(find('is', 'This is great').expandRight().text, 'is great');
      expect(find('is', 'This is great').expandLeft().text, 'This is');
      expect(find('art', 'I started my art class').expandLeft().text, 'my art');
    });

    test('expands from the tapped occurrence of a repeated word', () {
      const sentence = 'I want to go to school. Do you want to come?';

      expect(find('to', sentence, position: 2).expandRight().text, 'to go');
      expect(find('to', sentence, position: 4).expandRight().text, 'to school');
      expect(find('want to', sentence, position: 8).expandRight().text, 'want to come');
    });

    test('ends at the edges of the text', () {
      final whole = find('fox', 'brown fox').expandLeft();

      expect(whole.text, 'brown fox');
      expect(whole.canExpandLeft, isFalse);
      expect(whole.canExpandRight, isFalse);
      expect(whole.expandRight().text, 'brown fox');
    });

    test('keeps punctuation inside the phrase and drops it around', () {
      final phrase = find('apples', 'I love apples, pears and plums.');

      expect(phrase.text, 'apples');
      expect(phrase.expandRight().text, 'apples, pears');
      expect(find('plums', 'I love apples, pears and plums.').text, 'plums');
    });

    test('skips lone dashes and emoji, ignores markdown', () {
      const sentence = 'Try **winterize the** car — it helps 🙂';

      expect(find('car', sentence).expandRight().text, 'car it');
      expect(find('helps', sentence).canExpandRight, isFalse);
      expect(find('winterize', sentence).expandRight().text, 'winterize the');
    });

    test('a phrase that is not in the text stays alone', () {
      final phrase = find('totally different', 'I love apples.');

      expect(phrase.text, 'totally different');
      expect(phrase.canExpandLeft, isFalse);
      expect(phrase.canExpandRight, isFalse);
    });

    test('more than three words are a sentence, offered word by word', () {
      expect(find('look forward to', 'I look forward to it').isSentence, isFalse);

      final sentence = find("The dog and I saw the cat's x", "The dog and I saw the cat's x");
      expect(sentence.isSentence, isTrue);
      // Každé slovo jednou, z jednopísmenných jen „a“ a „I“
      expect(sentence.singleWords.map((w) => w.text), ['The', 'dog', 'and', 'I', 'saw', "cat's"]);
      // Vybrané slovíčko ví, kde ve větě je
      expect(sentence.singleWords[4].expandRight().text, 'saw the');
    });

    test('an empty phrase does not break', () {
      expect(find('', 'I love apples.').text, '');
      expect(find('...', '').canExpandLeft, isFalse);
    });
  });
}
