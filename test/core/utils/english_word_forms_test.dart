import 'package:aj_tudor/core/utils/english_word_forms.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  bool isForm(String text, String word) => RegExp('^(?:${wordFormsPattern(word)})\$').hasMatch(text);

  test('regular forms are recognized', () {
    const forms = {
      'work': ['work', 'works', 'worked', 'working'],
      'care': ['cares', 'cared', 'caring'],
      'study': ['studies', 'studied', 'studying'],
      'try': ['tries', 'tried', 'trying'],
      'plan': ['plans', 'planned', 'planning'],
      'box': ['boxes'],
      'big': ['bigger', 'biggest'],
    };
    for (final MapEntry(key: word, value: others) in forms.entries) {
      for (final form in others) {
        expect(isForm(form, word), isTrue, reason: '$word → $form');
      }
    }
  });

  test('irregular forms are recognized, also with the regular endings', () {
    const forms = {
      'be': ['be', 'is', 'were', 'been'],
      'go': ['goes', 'went', 'gone', 'going'],
      'have': ['has', 'had', 'having'],
      'fly': ['flies', 'flew', 'flown', 'flying'],
      'buy': ['buys', 'bought', 'buying'],
      'lie': ['lies', 'lay', 'lying'],
      'child': ['children'],
      'shelf': ['shelves'],
    };
    for (final MapEntry(key: word, value: others) in forms.entries) {
      for (final form in others) {
        expect(isForm(form, word), isTrue, reason: '$word → $form');
      }
    }
  });

  test('other words are not forms', () {
    expect(isForm('cars', 'care'), isFalse);
    expect(isForm('daily', 'day'), isFalse);
    expect(isForm('upon', 'on'), isFalse);
    expect(isForm('ate', 'at'), isFalse);
  });

  test('the case does not matter and both apostrophes work', () {
    expect(isForm('works', 'Work'), isTrue);
    expect(isForm('o’clock', "o'clock"), isTrue);
    expect(RegExp('^(?:${exactWordPattern("don't")})\$').hasMatch('don’t'), isTrue);
    expect(RegExp('^(?:${exactWordPattern('work')})\$').hasMatch('works'), isFalse);
  });
}
