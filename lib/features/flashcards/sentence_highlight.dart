/// Usek vety, ktery se na rubu karticky podtrhne.
typedef HighlightRange = ({int start, int end});

/// Nejvys tolik slov muze mit vyraz, aby se ve vete hledala i jeho jednotliva slova.
const int _maxWordsForWordMatch = 4;

/// Koncovky, se kterymi se slovo z karticky ve vete jeste pozna (take -> takes, cared).
const String _suffixes = r"(?:s|es|d|n|ly|'s|’s)";

/// Tvary, které se koncovkou poznat nedají: častá nepravidelná slovesa a zástupná slova
/// (clear one's head → cleared my head).
const Map<String, String> _otherForms = {
  'be': 'am|is|are|was|were|been|being',
  'have': 'has|had|having',
  'do': 'does|did|done|doing',
  'go': 'goes|went|gone|going',
  'get': 'gets|got|gotten|getting',
  'come': 'comes|came|coming',
  'become': 'becomes|became|becoming',
  'take': 'takes|took|taken|taking',
  'make': 'makes|made|making',
  'give': 'gives|gave|given|giving',
  'find': 'finds|found|finding',
  'keep': 'keeps|kept|keeping',
  'feel': 'feels|felt|feeling',
  'think': 'thinks|thought|thinking',
  'tell': 'tells|told|telling',
  'say': 'says|said|saying',
  'see': 'sees|saw|seen|seeing',
  'buy': 'buys|bought|buying',
  'spend': 'spends|spent|spending',
  'speak': 'speaks|spoke|spoken|speaking',
  'write': 'writes|wrote|written|writing',
  'fall': 'falls|fell|fallen|falling',
  'run': 'runs|ran|running',
  "one's": 'my|your|his|her|its|our|their',
  'oneself': 'myself|yourself|himself|herself|itself|ourselves|yourselves|themselves',
};

/// Mezera ve větě na líci kartičky.
const String sentenceGap = '_____';

/// Hranice vět v delším textu (replika tutora): konec věty a za ním velké písmeno.
final RegExp _sentenceBreak = RegExp('(?<=[.!?…]["”“]?)\\s+(?=["„“]?\\p{Lu})', unicode: true);

final RegExp _letter = RegExp(r'[\p{L}\p{N}]', unicode: true);

/// Věta z hovoru s mezerou místo výrazu z kartičky [phrase], ať je na líci vidět, kam patří.
///
/// Výraz může být ve větě v jiném tvaru (work on → working on). Z delšího [text]u zůstane jen
/// věta, ve které výraz je. Vrátí null, když ho žádná nemá (třeba původní chybná věta
/// studenta), nebo když v ní kromě něj nic není.
String? sentenceWithGap(String? text, String phrase) {
  if (text == null) return null;
  for (final variant in phrase.split(' / ')) {
    final words = _words(variant);
    if (words.length > 1 && words.first.toLowerCase() == 'to') words.removeAt(0);
    if (words.isEmpty) continue;

    final whole = words.map((word) => '(?:${_inflected(word)})').join(r'[\s,-]+');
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
      if (position > 0 && result.contains(_letter)) return result;
    }
  }
  return null;
}

List<String> _words(String phrase) => [
      for (final m in RegExp(r"[\p{L}\p{N}'’]+", unicode: true).allMatches(phrase)) m.group(0)!,
    ];

/// Najde ve [sentence] vyraz z karticky [phrase], at ho student ve vete hned vidi.
///
/// Nejdriv se hleda cely vyraz (bez ohledu na velikost pismen). Kdyz ve vete neni,
/// u kratkeho vyrazu se hledaji jeho jednotliva slova i s beznymi koncovkami;
/// kratka slova jako "to" nebo "of" se samostatne nepodtrhavaji.
List<HighlightRange> highlightRanges(String sentence, String phrase) {
  final words = _words(phrase);
  if (sentence.trim().isEmpty || words.isEmpty) return const [];

  final whole = _matches(sentence, words.map(_literal).join(r'[\s,-]+'));
  if (whole.isNotEmpty) return whole;
  if (words.length > _maxWordsForWordMatch) return const [];

  final ranges = <HighlightRange>[];
  for (final word in words) {
    if (words.length > 1 && word.length < 3) continue;
    ranges.addAll(_matches(sentence, _inflected(word)));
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

/// Slovo jako regularni vyraz, ktery prijme oba druhy apostrofu.
String _literal(String word) => RegExp.escape(word).replaceAll(RegExp("['’]"), "['’]");

/// Slovo vcetne beznych anglickych tvaru (take -> takes/taking, study -> studies, run -> running).
String _inflected(String word) {
  final lower = word.toLowerCase();
  final others = _otherForms[lower.replaceAll('’', "'")];
  if (others != null) return '${_literal(word)}|$others';
  if (lower.length < 3) return _literal(word);

  final last = lower[lower.length - 1];
  final stem = _literal(lower.substring(0, lower.length - 1));
  return [
    '${_literal(lower)}(?:${RegExp.escape(last)}?(?:ing|ed|er|ers|est|en)|$_suffixes)?',
    if (lower.length >= 4 && last == 'e') '$stem(?:ing|ed|er|ers|est|en)',
    if (lower.length >= 4 && last == 'y') '${stem}i(?:es|ed|er|ers|est|ly)',
  ].join('|');
}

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
