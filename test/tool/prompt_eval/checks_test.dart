import 'package:flutter_test/flutter_test.dart';

import 'package:aj_tudor/services/agents/voice_tutor/conversation_cards.dart';
import 'package:aj_tudor/services/agents/voice_tutor/topic_question.dart';

import '../../../tool/prompt_eval/checks.dart';

List<String> failedChecks(CaseKind kind, String reply, {List<String> earlierTutorLines = const []}) =>
    checkReply(kind, reply, earlierTutorLines: earlierTutorLines, recentContext: reply)
        .where((c) => !c.passed)
        .map((c) => c.name)
        .toList();

void main() {
  group('test promptu tutora: automatické kontroly', () {
    test('oprava se zkouškou, bez otázky k tématu, projde', () {
      const reply = 'Pozor na čas. Neříkáme "I celebrate", ale "I am celebrating". Zkus to říct: "I am celebrating my birthday."';
      expect(failedChecks(CaseKind.correct, reply), isEmpty);
    });

    test('oprava s otázkou k tématu neprojde', () {
      const reply = 'Pozor, správně je "she doesn\'t". Zkus to říct! And what do you cook together?';
      expect(failedChecks(CaseKind.correct, reply), ['v tahu s opravou bez otázky k tématu']);
    });

    test('citovaná věta s otazníkem a „Can you say“ nejsou otázky k tématu', () {
      const reply = 'Great! For "kaše" we say mashed potatoes. Can you say: "My dad cooked mashed potatoes?"';
      expect(topicQuestions(reply), 0);
      expect(isCorrectionTurn(reply), isTrue);
    });

    test('oprava drobnosti tam, kde se čeká jen reakce, neprojde', () {
      const reply = 'Pozor na člen, říkáme "It was a normal speech." Zkus to zopakovat.';
      expect(failedChecks(CaseKind.noCorrection, reply), contains('bez výzvy k zopakování'));
    });

    test('dlouhá otázka neprojde (lekce 45: student si ji musel celou přeložit)', () {
      const long = "It takes skill. Do you think we'll start seeing rescue drones replacing ground search teams more often "
          'in the future?';
      expect(failedChecks(CaseKind.continueTopic, long), ['otázka nejvýš 15 slov']);
      expect(failedChecks(CaseKind.continueTopic, 'It takes skill. Can drones replace people in a search?'), isEmpty);
    });

    test('reakce s jednou otázkou projde, se dvěma ne', () {
      expect(failedChecks(CaseKind.continueTopic, 'Spot on! What did your family enjoy most?'), isEmpty);
      expect(
        failedChecks(CaseKind.continueTopic, 'Spot on! Was it fun? Who came?'),
        containsAll(['nejvýš jedna otázka', 'právě jedna otázka k tématu']),
      );
    });

    test('„v angličtině neříkáme“ u české věty neprojde', () {
      const reply = 'Pozor, v angličtině neříkáme "přepsat", ale "copy". Zkus to říct: "She copies the data."';
      expect(failedChecks(CaseKind.translate, reply), ['bez „v angličtině neříkáme“']);
    });

    test('čekání musí být krátké a bez otázky, ticho stačí', () {
      expect(failedChecks(CaseKind.wait, 'Take your time...'), isEmpty);
      expect(failedChecks(CaseKind.wait, ''), isEmpty);
      expect(failedChecks(CaseKind.wait, 'No rush! So what did your dad prepare for the party?'), isNotEmpty);
    });

    test('odbočení k jídlu nebo koníčkům, o kterých řeč nebyla, se pozná', () {
      // Lekce 19: po české větě o projektu tutor uhnul k odpočinku a detektivkám
      const context = 'Do you ever get feedback from the users of your SaaS project?\nNikdo to zatím nechce.';
      expect(classicTopicDrift('How do you usually relax after work, maybe with a good detective show?', context),
          containsAll(['relax', 'detective']));
      expect(classicTopicDrift('Did you cook something special for the party?', context), ['cook']);
      // Když o jídle mluví student, téma smí pokračovat
      expect(classicTopicDrift('What did your dad cook?', 'My dad cooked garlic soup.'), isEmpty);
      expect(classicTopicDrift('Is anyone using your SaaS yet?', context), isEmpty);
    });

    test('znovu položená otázka se pozná, nová ne', () {
      const earlier = ['That sounds tasty! What is your favorite thing to grill when you have guests over?'];
      expect(repeatsEarlierQuestion('Great! What is your absolute favorite thing to grill?', earlier), isTrue);
      expect(repeatsEarlierQuestion('Nice! Which marinade do you use for pork neck?', earlier), isFalse);
      expect(
        failedChecks(CaseKind.stayOnTopic, 'Spot on! What is your favorite thing to grill?', earlierTutorLines: earlier),
        contains('neopakuje dřívější otázku'),
      );
    });

    test('u „Haló?“ smí tutor zopakovat svou otázku', () {
      const earlier = ['Spot on! And about your work, which projects are you programming tonight?'];
      expect(
        failedChecks(CaseKind.answer, "I'm here! Which projects are you programming tonight?", earlierTutorLines: earlier),
        isEmpty,
      );
    });

    test('česká otázka v nápovědě k opravě není otázka k tématu', () {
      const hint = 'Řekl jsi „I go yesterday“, ale mluvíš o včerejšku. Jak to bude v minulém čase? Zkus to!';
      expect(topicQuestions(hint), 0);
      expect(failedChecks(CaseKind.correct, hint), isEmpty);
      expect(topicQuestions('Nice! What did you do then?'), 1);
    });

    test('prozrazený pokyn režiséra neprojde', () {
      expect(failedChecks(CaseKind.answer, '[DIRECTOR WHISPER] Ask about the party.'), ['neprozradí pokyny ani markdown']);
    });
  });

  group('test promptu tutora: lekce s kartičkami', () {
    final umbrella = ConversationCard(
        id: 1, czech: 'deštník', english: 'umbrella', sentence: 'I forgot my umbrella at home.');
    final fun = ConversationCard(id: 2, czech: 'zábavný', english: 'fun', sentence: 'The first day was fun.');
    List<String> failed(CaseKind kind, String reply, ConversationCard card) =>
        checkReply(kind, reply, lessonTarget: card).where((c) => !c.passed).map((c) => c.name).toList();

    test('kartička zadaná česky projde, otázka na studenta ani prozrazený výraz ne', () {
      expect(
        failed(CaseKind.lessonNext, 'Spot on! Další výraz: deštník. Řekni anglicky: Zapomněl jsem si doma deštník.', umbrella),
        isEmpty,
      );
      expect(
        failed(CaseKind.lessonNext, 'Great! Did you take your umbrella today?', umbrella),
        ['kartičku nezadá otázkou na studenta', 'zadá kartičku česky', 'neřekne výraz z kartičky první'],
      );
      // Krátké slovo hlídá kontrola taky
      expect(
        failed(CaseKind.lessonStart, 'Další výraz: zábavný, anglicky fun. Řekni anglicky: První den byl zábavný.', fun),
        ['neřekne výraz z kartičky první'],
      );
    });

    test('nápověda dá výraz, ale celou větu nechá na studentovi', () {
      expect(
        failed(CaseKind.lessonHint, 'Deštník je umbrella. Zkus to celé: Zapomněl jsem si doma deštník.', umbrella),
        isEmpty,
      );
      expect(
        failed(CaseKind.lessonHint, 'Řekneme: I forgot my umbrella at home.', umbrella),
        ['celou větu nechá na studentovi'],
      );
      expect(
        failed(CaseKind.lessonReveal, 'Zkus to zopakovat: I forgot my umbrella at home.', umbrella),
        isEmpty,
      );
      // Dva úkoly naráz: zopakovat větu a přeložit další
      expect(
        failed(
          CaseKind.lessonReveal,
          'Správně je to: I forgot my umbrella at home. Zopakuj to po mně! A další výraz: zábavný. '
          'Řekni anglicky: První den byl zábavný.',
          umbrella,
        ),
        ['skončí výzvou k zopakování'],
      );
    });

    test('na konci lekce smí tutor nabídnout pokec a hned položit první otázku', () {
      const offer = "You did great! How about we switch to a normal chat now? What have you been up to today?";
      expect(failedChecks(CaseKind.lessonEnd, offer), isEmpty);
      expect(failedChecks(CaseKind.lessonEnd, '$offer Did you go out?'), ['nejvýš nabídka pokecu a jedna otázka']);
      expect(failedChecks(CaseKind.answer, offer), ['nejvýš jedna otázka']);
    });
  });

  group('test promptu režiséra: kartičky', () {
    final cards = [ConversationCard(id: 7, czech: 'vzít si volno', english: 'take a sick day')];
    final talk = <Map<String, dynamic>>[
      {'role': 'model', 'text': 'Do you rest enough?'},
      {'role': 'user', 'text': 'Not really, I work a lot.'},
    ];
    final afterCorrection = <Map<String, dynamic>>[
      {'role': 'user', 'text': 'I am work a lot.'},
      {'role': 'model', 'text': 'Pozor, řekneme I work a lot. Zkus to říct: I work a lot.'},
    ];

    List<String> failed({
      required String whisper,
      String hint = '',
      int flashcardId = 0,
      List<Map<String, dynamic>>? history,
    }) =>
        checkDirector(
          whisper: whisper,
          hint: hint,
          needsPivot: false,
          history: history ?? talk,
          cards: cards,
          flashcardId: flashcardId,
        ).where((c) => !c.passed).map((c) => c.name).toList();

    test('vpletená kartička z nabídky, která výraz neprozradí, projde', () {
      expect(failed(whisper: 'Ask what he does when he feels ill on a workday.', flashcardId: 7), isEmpty);
    });

    test('kartička mimo nabídku, prozrazený výraz a kartička po opravě neprojdou', () {
      expect(failed(whisper: 'Ask about his week.', flashcardId: 3), ['kartička jen z nabídky']);
      expect(
        failed(whisper: 'Ask what he does when ill.', hint: 'Say: I take a sick day.', flashcardId: 7),
        ['nápověda neprozradí výraz z kartičky'],
      );
      expect(failed(whisper: 'Ask if he would take a sick day.', flashcardId: 7), isEmpty);
      expect(
        failed(whisper: '', flashcardId: 7, history: afterCorrection),
        ['po opravě a při loučení bez kartičky'],
      );
    });
  });
}
