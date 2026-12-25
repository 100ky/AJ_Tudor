/// Otázky tutora k tématu a jejich délka.
///
/// Čistý Dart bez Flutteru: stejné měření používá i test promptů (`tool/prompt_eval`).
library;

/// Kolik slov má mít nejvýš otázka tutora podle promptu.
const int targetQuestionWords = 12;

/// Od kolika slov výš tutor dostane skryté připomenutí. Rezerva proti [targetQuestionWords]
/// je záměr: „Do you still have to wrap everything, or is that part finished too?“ má
/// 13 slov a rozumět se jí dá.
const int maxQuestionWords = 15;

final RegExp _repeatRequest = RegExp(
  r'zkus|zopakuj|zopakov|try saying|try to say|try it|say it|can you say|could you say|repeat',
  caseSensitive: false,
);

// Citovaná anglická věta k zopakování může končit otazníkem, otázkou k tématu ale není
final RegExp _quoted = RegExp(r'"[^"]*"|„[^“”"]*[“”"]|“[^”]*”');

// Česká otázka je nápověda k opravě („Jak to bude v minulém čase?“) nebo doptání,
// otázky k tématu klade tutor anglicky
final RegExp _czechQuestion = RegExp(r'[ěščřžýáíéůúťďň]|^(jak|co|kdy|kde|proč|kter|myslíš)\b', caseSensitive: false);

/// Věty odpovědi (dělené za . ! ? …).
List<String> sentencesOf(String reply) => reply
    .replaceAll(_quoted, '"…"')
    .split(RegExp(r'(?<=[.!?…])\s+'))
    .map((s) => s.trim())
    .where((s) => s.isNotEmpty)
    .toList();

/// Zda věta vybízí studenta, ať něco zopakuje nebo zkusí říct.
bool isRepeatRequest(String sentence) => _repeatRequest.hasMatch(sentence);

/// Počet slov odpovědi.
int wordCount(String reply) =>
    reply.split(RegExp(r'\s+')).where((w) => RegExp(r'\w').hasMatch(w)).length;

Iterable<String> _topicQuestionsOf(String reply) => sentencesOf(reply)
    .where((s) => s.endsWith('?') && !isRepeatRequest(s) && !_czechQuestion.hasMatch(s));

/// Počet otázek k tématu: anglické věty s otazníkem mimo citace, které nejsou výzvou k zopakování.
int topicQuestions(String reply) => _topicQuestionsOf(reply).length;

/// Délka nejdelší otázky k tématu ve slovech (0 bez otázky).
int longestQuestionWords(String reply) => _topicQuestionsOf(reply)
    .fold(0, (longest, s) => wordCount(s) > longest ? wordCount(s) : longest);

/// Zda se studentovi na úrovni [targetLevel] délka otázek hlídá. Na B2 má tutor mluvit
/// jako s rodilým mluvčím, tam prompt otázky neomezuje.
bool limitsQuestionLength(String targetLevel) => targetLevel.toUpperCase() != 'B2';

/// Zda má tutor po promluvě [reply] dostat připomenutí, ať se ptá kratšími otázkami.
bool needsShorterQuestions(String reply, {required String targetLevel}) =>
    limitsQuestionLength(targetLevel) && longestQuestionWords(reply) > maxQuestionWords;
