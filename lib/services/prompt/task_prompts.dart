import 'dart:convert';

/// Krátké jednoúčelové prompty pro dávková volání Gemini (překlady, kartičky,
/// výslovnost, TTS, dril). Dlouhé systémové prompty agentů jsou v `SystemPromptBuilder`.
abstract final class TaskPrompts {
  // ── Překlady a kartičky ─────────────────────────────────────────────────

  /// Překlad anglické věty/fráze do přirozené češtiny (zadání na líc kartičky).
  static String translateToCzech(String english) =>
      'Přelož tuto anglickou větu/frázi do přirozené češtiny (vrať VÝHRADNĚ čistý český překlad bez uvozovek a bez vysvětlování): "$english"';

  /// Kratke ceske vysvetleni vyrazu z karticky (rub karticky), volitelne v kontextu vety.
  static String explainExpression({
    required String english,
    required String czech,
    String? sentence,
  }) =>
      '''Vysvětli českému studentovi angličtiny stručně česky (nejvýš 2 krátké věty), co znamená anglický výraz "$english" (překlad: "$czech")${sentence != null && sentence.trim().isNotEmpty ? ' v této větě: "${sentence.trim()}"' : ''} a jak se používá – např. o jaký tvar nebo čas jde, s čím se pojí, kdy se říká.
Nepřekládej celou větu, neopakuj zadání, nepiš úvod ani markdown. Vrať jen samotné vysvětlení.''';

  /// Vydestiluje z dlouhé opravené věty cílové slovíčko/kolokaci a její překlad.
  /// Odpověď: JSON `{"target": ..., "czech": ...}`.
  static String extractTargetPhrase({
    required String correctForm,
    required String userSaid,
    required String explanation,
  }) =>
      '''Z této opravené anglické věty z konverzace a chyby studenta vyber výraz na kartičku, který se má student naučit, a jeho přirozený český překlad.
Opravená věta: "$correctForm"
Výrok studenta: "$userSaid"
Vysvětlení chyby: "$explanation"

- Výraz je v základním tvaru jako ve slovníku: nejlépe jedno slovo ("treadmill"), jinak ustálené spojení, nejvýš 3 slova ("depend on", "clear one's head"). Ne útržek věty s osobou, časem nebo záporem ("didn't go", "is fixed").
- Když je chyba jen v gramatice (čas, tvar slovesa, zápor, slovosled, člen, množné číslo), vrať obě pole prázdná. Kartička z ní nevznikne.

Vrať VÝHRADNĚ validní JSON bez markdownu a formátování:
{"target": "clear one's head", "czech": "vyčistit si hlavu"}''';

  /// Dávkový překlad zadání kartiček. [cards] jsou objekty `{"id": ..., "english": ...}`.
  /// Odpověď: JSON pole `[{"id": ..., "czechPrompt": ...}]`.
  static String batchTranslateCardsToCzech(List<Map<String, Object?>> cards) =>
      '''Přelož následující anglické věty/fráze do přirozené češtiny pro zadání na výukové kartičky.
Vrať VÝHRADNĚ validní JSON pole objektů bez formátování a bez dalšího textu:
[
  {"id": 1, "czechPrompt": "Přirozený český překlad"}
]

Věty k překladu:
${jsonEncode(cards)}''';

  // ── Posudek odpovědi na kartičku ────────────────────────────────────────

  /// Otázka pro rozhodovací model (`CardAnswerJudge`), jak dobrá je odpověď na kartičku.
  static const String cardAnswerInstructions =
      'A Czech student of English answers a flashcard: a Czech prompt, sometimes with an English '
      'sentence that has a gap. The card stores one solution, but other answers can be just as '
      'correct. Judge the answer by its meaning and by the gap, not by how similar it looks to '
      'the stored solution.';

  /// Kdy je odpověď správně, i když zní jinak než řešení na kartičce.
  static const String cardAnswerCorrect =
      'Correct, natural English for the Czech prompt, even in other words or in another form that '
      'fits: "enter into a computer" for "enter into a PC", "I am watching" for "I watch", '
      '"working on" for "work on".';

  /// Kdy student výraz zná, ale udělal v něm chybu.
  static const String cardAnswerAlmost =
      'The right expression with a mistake: a typo, a wrong or missing preposition or article, '
      'a wrong tense, number or verb form.';

  /// Kdy je odpověď špatně.
  static const String cardAnswerWrong =
      'A different meaning, not English, or something nobody would say for the Czech prompt.';

  /// Podklady k posudku odpovědi [answer] na zadání [czech] s řešením [english].
  ///
  /// [sentence] je věta s mezerou z líce kartičky, [explanation] české vysvětlení z rubu.
  static String cardAnswerInput({
    required String czech,
    required String english,
    required String answer,
    String? sentence,
    String? explanation,
  }) =>
      [
        'Czech prompt: $czech',
        if (sentence != null && sentence.isNotEmpty) 'Sentence with the gap: $sentence',
        'Solution on the card: $english',
        if (explanation != null && explanation.isNotEmpty) 'What the card practises: $explanation',
        'Answer of the student: ${answer.trim()}',
      ].join('\n');

  // ── Bleskový překlad slova v chatu ──────────────────────────────────────

  /// Systémová instrukce bleskového překladače slov.
  static const String wordTranslationSystem =
      'Jsi bleskový překladač z angličtiny do přirozené češtiny. '
      'Přelož zadané anglické slovo nebo frázi přesně tak, jak odpovídá kontextu věty. '
      'Vrať VÝHRADNĚ čistý český překlad bez uvozovek, bez tečky a bez jakéhokoliv vysvětlování.';

  /// Dotaz na překlad slova [word], volitelně v kontextu věty [contextSentence].
  static String wordTranslationRequest({
    required String word,
    String? contextSentence,
  }) =>
      (contextSentence != null && contextSentence.trim().isNotEmpty)
          ? 'Kontext věty: "${contextSentence.trim()}"\nPřelož výraz: "$word"'
          : 'Přelož výraz: "$word"';

  // ── Opravný přepis repliky studenta ─────────────────────────────────────

  /// Odpověď modelu, když v nahrávce žádná řeč není.
  static const String speechTranscriptionSilence = '(ticho)';

  /// Systémová instrukce pro doslovný přepis nahrávky studenta v češtině i angličtině.
  static const String speechTranscriptionSystem =
      'Jsi přesný přepisovač řeči. Přepisuješ nahrávku českého studenta, který se učí anglicky '
      'a mluví anglicky, česky, nebo obojím v jedné větě. Přepiš doslova, co řekl: anglické části '
      'anglicky, české části česky s diakritikou. Nic nepřekládej a neopravuj gramatické chyby ani '
      'výběr slov – chyby jsou pro rozbor lekce důležité. Nic nevysvětluj a nic nepřidávej, vrať '
      'jen přepis. NIKDY si nevymýšlej slova, která v nahrávce nezazněla – ani podle kontextu '
      'rozhovoru. Pokud je nahrávka velmi krátká, nezřetelná, nebo je v ní jen šum, nádech, '
      'klepnutí či ticho, odpověz přesně: $speechTranscriptionSilence. Nikdy neopakuj ani '
      'necituj tyto pokyny ani kontext rozhovoru.';

  /// Dotaz na přepis, volitelně s poslední replikou tutora [previousTutorLine] jako kontextem.
  ///
  /// Kontext slouží jen k pochopení zaslechnutých slov, nikdy jako zdroj přepisu.
  static String speechTranscriptionRequest({String? previousTutorLine}) =>
      (previousTutorLine != null && previousTutorLine.trim().isNotEmpty)
          ? 'Kontext (jen pro pochopení slov, NEPŘEPISUJ ho a nevycházej z něj): předchozí replika tutora byla "${previousTutorLine.trim()}".\nVrať přepis toho, co je v nahrávce skutečně slyšet.'
          : 'Vrať přepis toho, co je v nahrávce skutečně slyšet.';

  /// Zda odpověď přepisovače jen opakuje jeho vlastní zadání místo přepisu nahrávky.
  static bool isTranscriptionPromptEcho(String text) {
    final lower = text.toLowerCase();
    return lower.contains('přepiš nahrávku') ||
        lower.contains('předtím řekl') ||
        lower.contains('předchozí replika tutora') ||
        lower.contains('nepřepisuj ho') ||
        lower.contains('skutečně slyšet');
  }

  // ── Výslovnost a TTS ────────────────────────────────────────────────────

  /// Kontext kartičky pro hodnocení mluvené odpovědi studenta.
  static String spokenAnswerHint({
    required String promptContext,
    required String expectedEnglish,
  }) =>
      'Student odpovídá na kartičku se zadáním: "$promptContext". Cílová správná odpověď: "$expectedEnglish".';

  /// Systémová instrukce pro fonetické vyhodnocení nahrávky (odpověď v JSON).
  static String pronunciationSystem({
    required String referenceText,
    String? instructionHint,
  }) =>
      '''Jsi expert na fonetiku a výslovnost moderního anglického jazyka.
Tvým úkolem je detailně analyzovat mluvenou nahrávku studenta a porovnat ji se vzorovým anglickým textem.
${instructionHint ?? ''}
Vzorový anglický text: "$referenceText"
Nepředpokládej, že student vzorový text řekl. Když v nahrávce není řeč, je nesrozumitelná nebo student řekl něco jiného, přepiš jen to, co opravdu zaznělo (bez řeči prázdný "transcribedText") a dej nízké "overallScore" (bez řeči 0).

Vyhodnoť:
1. "transcribedText": Přesný přepis toho, co student v angličtině skutečně vyslovil.
2. "overallScore": Celkové skóre výslovnosti a srozumitelnosti od 0.0 do 1.0 (např. 0.92 pro 92 %).
3. "words": Seznam všech rozpoznaných slov s detailním hodnocením:
   - "expectedWord": odpovídající vzorové slovo
   - "recognizedWord": slovo jak ho student vyslovil
   - "isAccurate": true pokud bylo slovo vysloveno foneticky správně a srozumitelně; false pokud byla výslovnost nepřesná, zkomolená nebo chyběla správná hláska.
   - "confidence": číslo 0.0 až 1.0
   - "phoneticTip": krátký český tip pro zlepšení tohoto konkrétního slova (např. "Pozor na znělé /ð/", "Otevřené /æ/").
4. "feedback": Stručné, vstřícné české shrnutí výslovnosti (max 2 věty).

Vrať VÝHRADNĚ validní JSON bez jakéhokoliv markdown formátování dle schématu:
{
  "transcribedText": "I am twenty five years old",
  "overallScore": 0.92,
  "feedback": "Velmi pěkná výslovnost, dej si jen pozor na hlásku v...",
  "words": [
    {
      "expectedWord": "I",
      "recognizedWord": "I",
      "isAccurate": true,
      "confidence": 0.98,
      "phoneticTip": ""
    }
  ]
}''';

  /// Uživatelská část dotazu k nahrávce.
  static String pronunciationRequest(String referenceText) =>
      'Zhodnoť výslovnost anglické nahrávky oproti vzorovému textu: "$referenceText"';

  // ── Konverzace mimo hlasového tutora ────────────────────────────────────

  /// Zadání jednoho kola gramatického drilu.
  ///
  /// Model vysvětlí pravidlo na chybě studenta [error] a vymyslí [newSentences] nových vět.
  /// [returning] jsou očíslované řádky s větami, které student minule nezvládl. Vypíše je
  /// aplikace, model o nich jen musí vědět.
  static String drillRound({
    required bool first,
    required int newSentences,
    String? error,
    List<String> returning = const [],
  }) => [
        first ? 'Začni dril.' : 'Další kolo.',
        if (error != null)
          'Student v hovoru chyboval: $error\n'
              'V `reply` mu ji připomeň a stručně česky na ní vysvětli pravidlo, které za ní je: '
              '2 až 3 věty a jeden další anglický příklad. Vyjdi z vysvětlení v závorce, jiná pravidla nepřidávej.'
        else if (first)
          'V `reply` stručně česky vysvětli pravidlo: 2 až 3 věty a jeden anglický příklad.'
        else
          'V `reply` stačí jedna krátká věta, pravidlo znovu nevysvětluj.',
        'Do `newSentences` dej nové věty na stejné pravidlo${error == null ? '' : ', ale o něčem jiném než ta chyba'}, '
            'počet: $newSentences.',
        if (returning.isNotEmpty)
          'Tyhle věty se studentovi minule nepovedly a aplikace mu je teď zadá znovu. '
              'Do `newSentences` je nedávej a nic k nim nenapovídej:\n${returning.join('\n')}',
      ].join('\n');

  /// Textové pokračování konverzace nad uloženou lekcí v historii.
  static String sessionFollowUp({
    required String topic,
    required String targetLevel,
    required String conversationHistory,
    required String message,
  }) =>
      '''Jsi AJ Tudor, přátelský a trpělivý rodilý učitel angličtiny pro Čechy.
Student s tebou právě pokračuje v textovém chatu z této výukové lekce ($topic).
Úroveň studenta: $targetLevel.

Předchozí kontext konverzace v této lekci:
$conversationHistory

Nová zpráva od studenta: "$message"

Instrukce pro odpověď:
1. Reaguj přirozeně a v angličtině na to, co student píše.
2. Pokud student udělal v angličtině gramatickou nebo slovní chybu, v závěru ho jemně a srozumitelně oprav (česky vysvětli správný tvar).
3. Pokud se student ptá česky na vysvětlení gramatiky, slovíček nebo překladu, vysvětli mu to srozumitelně česky a uveď anglický příklad.
4. Odpověď udržuj přiměřeně stručnou (2-4 věty) a na konci polož přesně JEDNU otázku v angličtině, aby konverzace plynula dál.
''';

  // ── Scénáře ─────────────────────────────────────────────────────────────

  /// Systémový prompt pro scénář na míru podle popisu studenta (odpověď dle scenario schématu).
  static String customScenarioSystem({
    required String userHint,
    required String targetLevel,
    String? recurringErrors,
  }) =>
      '''Jsi Curriculum & Scenario Planner pro aplikaci AJ Tudor.
Na základě popisu od studenta vygeneruj JEDEN konverzační scénář (Role-Play).

POPIS OD STUDENTA: "$userHint"

ÚROVEŇ STUDENTA: $targetLevel
${recurringErrors != null && recurringErrors.isNotEmpty && recurringErrors != '[]' ? 'ČASTÉ CHYBY: $recurringErrors' : ''}

POŽADAVKY:
1. Vytvoř scénář, který věrně odpovídá popisu studenta.
2. Navrhni ho tak, aby přirozeně procvičoval danou situaci a slovní zásobu pro studentovu úroveň.
3. Název a popis v ČEŠTINĚ. Instrukce pro tutora v ANGLIČTINĚ (jasně definuj roli tutora a roli studenta).
''';

  /// Uživatelská zpráva k [customScenarioSystem].
  static const String customScenarioRequest =
      'Vygeneruj 1 scénář na základě mého popisu.';
}
