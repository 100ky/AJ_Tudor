import '../../services/gemini/gemini_rest_core.dart' show stripModelFormatting;
import '../../services/gemini/translation_service.dart';

/// Fráze vybraná k překladu a její místo v textu tutora.
///
/// Pracuje s celými slovy. Dřív se fráze hledala jako kus textu kdekoli ve větě, takže se
/// „is“ našlo uvnitř „This“ a rozšíření doprava udělalo z „This is great“ výběr „is is“.
class PhraseSelection {
  /// Slova textu bez formátování, i s interpunkcí. Samotná interpunkce (pomlčka) tu není.
  final List<String> _words;

  /// První slovo výběru a první slovo za ním.
  final int _start, _end;

  const PhraseSelection._(this._words, this._start, this._end);

  /// Najde [phrase] v textu [sentence]. Stejné slovo v něm může být víckrát, vybere se výskyt
  /// nejblíž pozici [position] (pořadí mezi slovy podle [isWord]).
  ///
  /// Když fráze v textu není, výběr tvoří jen ona sama a rozšířit nejde.
  factory PhraseSelection.find(String phrase, {required String sentence, int position = 0}) {
    final wanted = _split(phrase);
    final words = _split(sentence);
    final wantedKeys = wanted.map(_key).toList();
    final keys = words.map(_key).toList();

    int? best;
    for (var start = 0; wanted.isNotEmpty && start + wanted.length <= words.length; start++) {
      final matches = Iterable<int>.generate(wanted.length).every((i) => keys[start + i] == wantedKeys[i]);
      if (matches && (best == null || (start - position).abs() < (best - position).abs())) best = start;
    }

    if (best == null) return PhraseSelection._(wanted, 0, wanted.length);
    return PhraseSelection._(words, best, best + wanted.length);
  }

  /// Zda je kus textu mezi mezerami slovo, a ne jen interpunkce nebo emoji.
  static bool isWord(String token) => _letterOrDigit.hasMatch(token);

  /// Text fráze bez okolní interpunkce, který se překládá a ukládá na kartičku.
  String get text => WordTranslationService.cleanWord(_words.sublist(_start, _end).join(' '));

  /// Víc než tři slova: na kartičku se místo celé věty nabízí jednotlivá slovíčka.
  bool get isSentence => _end - _start > 3;

  bool get canExpandLeft => _start > 0;
  bool get canExpandRight => _end < _words.length;

  /// Výběr i se slovem před ním; bez takového slova beze změny.
  PhraseSelection expandLeft() => canExpandLeft ? PhraseSelection._(_words, _start - 1, _end) : this;

  /// Výběr i se slovem za ním; bez takového slova beze změny.
  PhraseSelection expandRight() => canExpandRight ? PhraseSelection._(_words, _start, _end + 1) : this;

  /// Jednotlivá slova fráze, každé jednou. Z jednopísmenných jen „a“ a „I“.
  List<PhraseSelection> get singleWords {
    final seen = <String>{};
    final result = <PhraseSelection>[];
    for (var i = _start; i < _end; i++) {
      final key = _key(_words[i]);
      if ((key.length > 1 || key == 'a' || key == 'i') && seen.add(key)) {
        result.add(PhraseSelection._(_words, i, i + 1));
      }
    }
    return result;
  }

  static final RegExp _letterOrDigit = RegExp(r'[\p{L}\p{N}]', unicode: true);

  static List<String> _split(String text) => stripModelFormatting(text).split(' ').where(isWord).toList();

  static String _key(String word) => WordTranslationService.cleanWord(word).toLowerCase();
}
