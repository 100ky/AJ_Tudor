import '../../core/utils/english_word_forms.dart';

/// Usek vety, ktery se na rubu karticky podtrhne.
typedef HighlightRange = ({int start, int end});

/// Nejvys tolik slov muze mit vyraz, aby se ve vete hledal i v jinem tvaru a po slovech.
const int _maxWordsForWordMatch = 4;

/// Zástupná slova z kartičky a co místo nich stojí ve větě (clear one's head → cleared my head).
const Map<String, String> _placeholders = {
  "one's": "one['’]s|my|your|his|her|its|our|their",
  'oneself': 'oneself|myself|yourself|himself|herself|itself|ourselves|yourselves|themselves',
};

/// Mezera ve větě na líci kartičky.
const String sentenceGap = '_____';

/// Hranice vět v delším textu (replika tutora): konec věty a za ním velké písmeno.
final RegExp _sentenceBreak = RegExp('(?<=[.!?…]["”“]?)\\s+(?=["„“]?\\p{Lu})', unicode: true);

final RegExp _letter = RegExp(r'[\p{L}\p{N}]', unicode: true);

/// Věta z hovoru s mezerou místo výrazu z kartičky [phrase], ať je na líci vidět, kam patří.
/// Null za stejných podmínek jako [sentenceWithPhrase].
String? sentenceWithGap(String? text, String phrase) => _findSentence(text, phrase)?.gapped;

/// Věta z hovoru, ve které je výraz z kartičky [phrase]. Z ní tutor v lekci zadává.
///
/// Výraz může být ve větě v jiném tvaru (work on → working on). Z delšího [text]u zůstane jen
/// věta, ve které výraz je. Vrátí null, když ho žádná nemá (třeba původní chybná věta
/// studenta), nebo když v ní kromě něj nic není.
String? sentenceWithPhrase(String? text, String phrase) => _findSentence(text, phrase)?.sentence;

({String sentence, String gapped})? _findSentence(String? text, String phrase) {
  if (text == null) return null;
  for (final variant in phrase.split(' / ')) {
    final words = _words(variant);
    if (words.length > 1 && words.first.toLowerCase() == 'to') words.removeAt(0);
    if (words.isEmpty) continue;

    final whole = _phrasePattern(words, _anyForm);
    for (final sentence in text.split(_sentenceBreak)) {
      final gapped = StringBuffer();
      var position = 0;
      for (final range in _matches(sentence, whole)) {
        gapped
          ..write(sentence.substring(position, range.start))
          ..write(sentenceGap);
        position = range.end;
      }
      gapped.write(sentence.substring(position));

      final result = gapped.toString().trim();
      if (position > 0 && result.contains(_letter)) return (sentence: sentence.trim(), gapped: result);
    }
  }
  return null;
}

List<String> _words(String phrase) => [
      for (final m in RegExp(r"[\p{L}\p{N}'’]+", unicode: true).allMatches(phrase)) m.group(0)!,
    ];

/// Najde ve [sentence] vyraz z karticky [phrase], at ho student ve vete hned vidi.
///
/// Kratky vyraz se hleda i v jinem tvaru (depend on -> depends on). Kdyz ve vete pohromade
/// neni, hledaji se jeho jednotliva slova; kratka slova jako "to" nebo "of" se samostatne
/// nepodtrhavaji. Dlouhy vyraz (cela veta) se hleda jen doslova.
List<HighlightRange> highlightRanges(String sentence, String phrase) {
  final words = _words(phrase);
  if (sentence.trim().isEmpty || words.isEmpty) return const [];

  final short = words.length <= _maxWordsForWordMatch;
  final whole = _matches(sentence, _phrasePattern(words, short ? _anyForm : exactWordPattern));
  if (whole.isNotEmpty || !short) return whole;

  final ranges = <HighlightRange>[];
  for (final word in words) {
    if (words.length > 1 && word.length < 3) continue;
    ranges.addAll(_matches(sentence, _anyForm(word)));
  }
  return _merge(ranges);
}

List<HighlightRange> _matches(String sentence, String pattern) {
  final regex = RegExp(
    "(?<![\\p{L}\\p{N}'’])(?:$pattern)(?![\\p{L}\\p{N}])",
    caseSensitive: false,
    unicode: true,
  );
  return [
    for (final m in regex.allMatches(sentence)) (start: m.start, end: m.end),
  ];
}

/// Vzor pro celý výraz: slova [words] za sebou, každé podle [pattern].
String _phrasePattern(List<String> words, String Function(String word) pattern) =>
    words.map((word) => '(?:${pattern(word)})').join(r'[\s,-]+');

/// Vzor pro jedno slovo v kterémkoli tvaru; za zástupné slovo platí to, co místo něj stojí.
String _anyForm(String word) =>
    _placeholders[word.toLowerCase().replaceAll('’', "'")] ?? wordFormsPattern(word);

/// Seradi useky a slouci ty, ktere se prekryvaji nebo dotykaji.
List<HighlightRange> _merge(List<HighlightRange> ranges) {
  if (ranges.length < 2) return ranges;
  ranges.sort((a, b) => a.start.compareTo(b.start));
  final merged = <HighlightRange>[ranges.first];
  for (final range in ranges.skip(1)) {
    final previous = merged.last;
    if (range.start <= previous.end) {
      merged[merged.length - 1] = (
        start: previous.start,
        end: range.end > previous.end ? range.end : previous.end,
      );
    } else {
      merged.add(range);
    }
  }
  return merged;
}
