import 'dart:math';

import '../../../core/utils/english_word_forms.dart';

/// Druh kartičky pro lekci.
enum CardKind {
  /// Slovíčko nebo ustálený výraz: na konkrétním slově záleží (winterize, take a sick day).
  vocabulary,

  /// Útržek dřívější opravené věty: jde o gramatiku, ne o přesná slova (didn't relax).
  grammar,
}

/// Kartička, kterou může splnit živý hovor: český výraz a jeho anglický cíl.
class ConversationCard {
  /// ID kartičky v databázi.
  final int id;

  /// Česká strana (líc kartičky).
  final String czech;

  /// Anglický cílový výraz (rub kartičky).
  final String english;

  /// Anglická věta s výrazem. V lekci ji tutor řekne česky a student anglicky. Null, když
  /// kartička takovou větu nemá.
  final String? sentence;

  /// Výrazy, které kartičku v replice splní (z rubu bez závorek, jednotlivé varianty). Slovíčko
  /// platí v kterémkoli tvaru, gramatika jen doslova. Prázdné u krátkého běžného slova („fun“):
  /// v pokecu by ho student řekl náhodou.
  final List<RegExp> patterns;

  /// Zda kartičku projde lekce. Krátké slovo v ní nevadí, tutor o něj žádá a splnění posoudí
  /// rozhodčí. Celou větu lekce neprojde.
  final bool fitsLesson;

  /// Slovíčko, nebo gramatika (viz [ConversationCards.kindOf]).
  final CardKind kind;

  /// Zda je cílem jednoslovný výraz (v pokecu ho ověřuje rozhodčí kvůli slovnímu druhu).
  final bool isSingleWord;

  /// Vytvoří kartičku pro hovor; vzory a druh se odvodí z [english] a [czech].
  ConversationCard({required this.id, required this.czech, required this.english, this.sentence})
      : patterns = ConversationCards.targetPatterns(
          english,
          anyForm: ConversationCards.kindOf(czech, english) == CardKind.vocabulary,
        ),
        fitsLesson = ConversationCards.fitsLesson(english),
        kind = ConversationCards.kindOf(czech, english),
        isSingleWord = ConversationCards.isSingleWordTarget(english);

  /// Zda [normalizedText] (viz [ConversationCards.normalize]) obsahuje cílový výraz.
  bool matches(String normalizedText) => patterns.any((p) => p.hasMatch(normalizedText));
}

/// Dnešní kartičky v živém hovoru (pokec).
///
/// Režisér dostane zásobu kartiček, které jdou dnes na opakování, a když se některá hodí
/// k tématu, navede tutora k situaci, ve které ji student použije. Kartičku splní replika,
/// ve které student cílový výraz řekl sám: tutor ho v posledních replikách neřekl, takže
/// nejde o zopakování po něm. Kontrola nevolá model.
class ConversationCards {
  /// Kolik kartiček najednou dostane režisér.
  static const int poolSize = 15;

  /// Nejdelší cílový výraz, který se v hovoru ověřuje. Delší kartičky jsou celé věty
  /// a student je skoro nikdy neřekne doslova.
  static const int maxTargetWords = 4;

  /// Jednoslovný cíl musí mít aspoň tolik písmen. Krátká běžná slova („go“, „has“,
  /// „fun“) student řekne pořád, takže by kartičku splnil náhodou.
  static const int minSingleWordLetters = 6;

  /// Kolik posledních replik tutora se kontroluje, jestli výraz neřekl on.
  static const int tutorLinesChecked = 4;

  /// Nejkratší odstup mezi dvěma vpletenými kartičkami, ať hovor nesklouzne do zkoušení.
  static const Duration cardSpacing = Duration(minutes: 2);

  final List<ConversationCard> _lessonCards;
  final List<ConversationCard> _cards;
  final DateTime Function() _clock;
  final Set<int> _woven = {};
  final List<ConversationCard> _recentlyWoven = [];
  final List<ConversationCard> _completed = [];
  DateTime? _lastWovenAt;

  /// Kartičky pro hovor; ty, které se v hovoru ověřit nedají, vynechá.
  /// [cards] mají být seřazené od nejdéle čekající.
  ConversationCards(Iterable<ConversationCard> cards, {DateTime Function()? clock})
      : _lessonCards = cards.where((c) => c.fitsLesson).toList(),
        _cards = cards.where((c) => c.patterns.isNotEmpty).toList(),
        _clock = clock ?? DateTime.now;

  /// Kartičky, které může splnit pokec.
  List<ConversationCard> get cards => List.unmodifiable(_cards);

  /// Kartičky, které může projít lekce: navíc i krátká běžná slova.
  List<ConversationCard> get lessonCards => List.unmodifiable(_lessonCards);

  /// Kartičky splněné v tomto hovoru.
  List<ConversationCard> get completed => List.unmodifiable(_completed);

  /// Nedávno vpletené kartičky (režisérem nebo změnou tématu), které ještě nebyly splněné.
  List<ConversationCard> get uncompletedWovenCards => [
        for (final card in _recentlyWoven)
          if (!_completed.any((d) => d.id == card.id)) card,
      ];

  /// Vybere až [count] dosud nevpletených kartiček pro změnu tématu (preferuje slovíčka)
  /// a posune zásobu dál, aniž by zablokoval další rady režiséra na [cardSpacing].
  List<ConversationCard> pickSampleForTopicChange({int count = 2, Random? random}) {
    final available = _cards
        .where((c) => !_woven.contains(c.id) && !_completed.any((d) => d.id == c.id))
        .toList();
    if (available.isEmpty || count <= 0) return const [];
    final vocab = available.where((c) => c.kind == CardKind.vocabulary).toList();
    final pool = List<ConversationCard>.from(vocab.length >= count ? vocab : available);
    pool.shuffle(random ?? Random());
    final picked = pool.take(count).toList();
    if (picked.isNotEmpty) {
      _woven.add(picked.first.id);
    }
    for (final card in picked) {
      _rememberWoven(card);
    }
    return picked;
  }

  /// Zásoba pro režiséra: nesplněné a dosud nevpletené kartičky, nejstarší první.
  /// Prázdná, dokud od poslední vpletené kartičky neuplynul [cardSpacing].
  List<ConversationCard> directorPool() {
    final last = _lastWovenAt;
    if (last != null && _clock().difference(last) < cardSpacing) return const [];
    return _cards
        .where((c) => !_woven.contains(c.id) && !_completed.any((d) => d.id == c.id))
        .take(poolSize)
        .toList();
  }

  /// Kartička podle ID, jinak null.
  ConversationCard? byId(int? id) {
    if (id == null) return null;
    for (final card in _cards) {
      if (card.id == id) return card;
    }
    return null;
  }

  /// Označí [card] jako splněnou jinak než doslovně (posudek rozhodčího lekce).
  /// Vrátí false, když už splněná je nebo do hovoru nepatří.
  bool markCompleted(ConversationCard card) {
    if (!_lessonCards.any((c) => c.id == card.id) || _completed.any((d) => d.id == card.id)) return false;
    _completed.add(card);
    return true;
  }

  /// Režisér kartičku vpletl do rady tutorovi; znovu ji v tomto hovoru nedostane.
  void markWoven(ConversationCard card) {
    _woven.add(card.id);
    _lastWovenAt = _clock();
    _rememberWoven(card);
  }

  void _rememberWoven(ConversationCard card) {
    _recentlyWoven.removeWhere((c) => c.id == card.id);
    _recentlyWoven.add(card);
    if (_recentlyWoven.length > 3) _recentlyWoven.removeAt(0);
  }

  /// Označí a vrátí kartičky, které splnila replika studenta [studentText].
  ///
  /// [recentTutorLines] jsou poslední repliky tutora před replikou studenta: výraz,
  /// který v nich zazněl, student jen zopakoval a kartičku nesplní.
  /// S [includeSingleWords] `false` se jednoslovné kartičky přeskočí (posoudí je
  /// rozhodčí přes [matchingSingleWords], protože doslovná shoda nepozná slovní druh).
  List<ConversationCard> completeBy(
    String studentText, {
    Iterable<String> recentTutorLines = const [],
    bool includeSingleWords = true,
  }) {
    final done = _matchingUncompleted(
      studentText,
      recentTutorLines: recentTutorLines,
      filter: (card) => includeSingleWords || !card.isSingleWord,
    );
    _completed.addAll(done);
    return done;
  }

  /// Nesplněné jednoslovné kartičky, jejichž slovo zaznělo ve [studentText] (a ne v [recentTutorLines]).
  /// V pokecu je pak posoudí rozhodčí, aby podstatné jméno („a program“) nesplnilo sloveso („programovat“).
  List<ConversationCard> matchingSingleWords(
    String studentText, {
    Iterable<String> recentTutorLines = const [],
  }) =>
      _matchingUncompleted(
        studentText,
        recentTutorLines: recentTutorLines,
        filter: (card) => card.isSingleWord,
      );

  List<ConversationCard> _matchingUncompleted(
    String studentText, {
    required Iterable<String> recentTutorLines,
    required bool Function(ConversationCard card) filter,
  }) {
    final said = normalize(studentText);
    if (said.isEmpty) return const [];
    final tutorSaid = recentTutorLines.map(normalize).toList();
    return [
      for (final card in _cards)
        if (filter(card) &&
            !_completed.any((d) => d.id == card.id) &&
            card.matches(said) &&
            !tutorSaid.any(card.matches))
          card,
    ];
  }

  // Pomocná slovesa, zápor a zájmena: kartička je útržek věty, ne slovíčko. Samotné „have“
  // tu není, „have a mental block“ je ustálený výraz.
  static final RegExp _grammarWords = RegExp(
    r'(^| )(not|do|does|did|am|is|are|was|were|be|been|being|has|had|will|would|i|he|she|it|we|they|you)( |$)',
  );

  // Tvary pomocných sloves a zápor: výraz s nimi je útržek věty, ne heslo ze slovníku.
  // Základní tvar „be“ (be good at) ani „have“ (have a mental block) sem nepatří.
  static final RegExp _fragmentWords =
      RegExp(r'(^| )(not|does|did|am|is|are|was|were|been|being|has|had)( |$)');

  /// Zda se [english] hodí na novou kartičku: krátký výraz, kterému student rozumí i bez věty.
  /// Celá věta ani její útržek („didn't go“, „is fixed“) to není, na ty si v lekci 49 stěžoval.
  static bool isCardTarget(String english) {
    final text = normalize(english);
    return text.isNotEmpty && text.split(' ').length <= maxTargetWords && !_fragmentWords.hasMatch(text);
  }

  // Gramatická poznámka na české straně („přepsal (minulý čas)“, „má (3. osoba j.č.)“)
  static final RegExp _grammarNote = RegExp(r'čas|\d\.\s*osob|tvar|sloves', caseSensitive: false);

  /// Druh kartičky: gramatika, když je cíl útržek věty (pomocné sloveso, zápor, zájmeno)
  /// nebo má česká strana gramatickou poznámku, jinak slovíčko. Typ chyby v databázi se na
  /// to nehodí („winterized“ je tam gramatika).
  static CardKind kindOf(String czech, String english) {
    if (_grammarNote.hasMatch(czech) || _grammarWords.hasMatch(normalize(english))) return CardKind.grammar;
    return CardKind.vocabulary;
  }

  /// Text pro porovnání: malá písmena, rozepsané zkratky (don't → do not, I'm → I am),
  /// bez apostrofů a interpunkce, mezery sjednocené.
  static String normalize(String text) {
    var s = text.toLowerCase().replaceAll(RegExp('[’‘`´]'), "'");
    s = s
        .replaceAll(RegExp(r"\bcan't\b"), 'can not')
        .replaceAll(RegExp(r'\bcannot\b'), 'can not')
        .replaceAll(RegExp(r"\bwon't\b"), 'will not')
        .replaceAll("n't", ' not')
        .replaceAll("'m", ' am')
        .replaceAll("'re", ' are')
        .replaceAll("'ve", ' have')
        .replaceAll("'ll", ' will')
        .replaceAll("'d", ' would')
        .replaceAll("'", '');
    s = s.replaceAll(RegExp(r'[^a-z0-9]+'), ' ');
    return s.trim();
  }

  static const String _word = '[a-z0-9]+';

  /// Zástupná slova z rubu kartičky a co za ně student může říct.
  static const Map<String, String> _placeholders = {
    'ones': '(?:my|your|his|her|its|our|their|ones)',
    'oneself': '(?:myself|yourself|himself|herself|itself|ourselves|yourselves|themselves|oneself)',
    'someone': _word,
    'somebody': _word,
    'sb': _word,
    'something': '$_word(?: $_word)?',
    'sth': '$_word(?: $_word)?',
  };

  /// Zda je některá platná varianta rubu [backText] jednoslovná (bez poznámky a úvodního „to“).
  static bool isSingleWordTarget(String backText) =>
      _targetVariants(backText).any((words) => words.length == 1);

  /// Zda se [backText] dá procvičit v lekci: výraz nejvýš [maxTargetWords] slov, i krátké slovo.
  static bool fitsLesson(String backText) => _targetVariants(backText, shortWords: true).isNotEmpty;

  static Iterable<List<String>> _targetVariants(String backText, {bool shortWords = false}) sync* {
    final withoutNotes = backText.replaceAll(RegExp(r'\([^)]*\)'), ' ');
    for (final variant in withoutNotes.split(RegExp('[/;]'))) {
      var words = normalize(variant).split(' ').where((w) => w.isNotEmpty).toList();
      if (words.length > 1 && words.first == 'to') words = words.sublist(1);
      if (words.isEmpty || words.length > maxTargetWords) continue;
      final literal = words.where((w) => !_placeholders.containsKey(w)).toList();
      if (literal.isEmpty) continue;
      if (!shortWords && words.length == 1 && words.single.length < minSingleWordLetters) continue;
      yield words;
    }
  }

  /// Vzory cílového výrazu z rubu kartičky. Varianty odděluje `/` nebo `;`, text
  /// v závorkách je poznámka. Úvodní „to“ u slovesa se vynechá a „be“ smí být
  /// v jakémkoli tvaru („be created for“ splní i „was created for“). S [anyForm] to platí
  /// pro všechna slova („depend on“ splní i „it depends on“). Prázdné, když se výraz v hovoru
  /// ověřit nedá (moc dlouhý, nebo krátké běžné slovo).
  static List<RegExp> targetPatterns(String backText, {bool anyForm = false}) {
    final patterns = <RegExp>[];
    for (final words in _targetVariants(backText)) {
      final parts = [
        for (var i = 0; i < words.length; i++)
          if (i == 0 && words[i] == 'be' && words.length > 1)
            '(?:be|am|is|are|was|were|been|being)'
          else
            _placeholders[words[i]] ??
                '(?:${anyForm ? wordFormsPattern(words[i]) : exactWordPattern(words[i])})',
      ];
      patterns.add(RegExp('(?:^| )${parts.join(' ')}(?= |\$)'));
    }
    return patterns;
  }
}
