import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:aj_tudor/services/prompt/task_prompts.dart';

void main() {
  group('TaskPrompts', () {
    test('translateToCzech quotes the English phrase', () {
      final prompt = TaskPrompts.translateToCzech('give up');
      expect(prompt, contains('"give up"'));
      expect(prompt, contains('VÝHRADNĚ čistý český překlad'));
    });

    test('extractTargetPhrase includes the sentence, student utterance and explanation', () {
      final prompt = TaskPrompts.extractTargetPhrase(
        correctForm: 'I need to clear my head.',
        userSaid: 'I need clean my head.',
        explanation: 'Ustálené spojení.',
      );
      expect(prompt, contains('Opravená věta: "I need to clear my head."'));
      expect(prompt, contains('Výrok studenta: "I need clean my head."'));
      expect(prompt, contains('Vysvětlení chyby: "Ustálené spojení."'));
      expect(prompt, contains('"target"'));
    });

    test('batchTranslateCardsToCzech embeds the cards as JSON', () {
      final cards = [
        {'id': 7, 'english': 'look forward to'},
      ];
      expect(TaskPrompts.batchTranslateCardsToCzech(cards), endsWith(jsonEncode(cards)));
    });

    test('wordTranslationRequest adds sentence context only when present', () {
      expect(
        TaskPrompts.wordTranslationRequest(word: 'run', contextSentence: '  I run daily. '),
        'Kontext věty: "I run daily."\nPřelož výraz: "run"',
      );
      expect(TaskPrompts.wordTranslationRequest(word: 'run'), 'Přelož výraz: "run"');
      expect(TaskPrompts.wordTranslationRequest(word: 'run', contextSentence: '  '),
          'Přelož výraz: "run"');
    });

    test('pronunciation prompts include the reference text and optional hint', () {
      final hint = TaskPrompts.spokenAnswerHint(
        promptContext: 'vzdát se',
        expectedEnglish: 'give up',
      );
      final system = TaskPrompts.pronunciationSystem(referenceText: 'give up', instructionHint: hint);
      expect(system, contains('Vzorový anglický text: "give up"'));
      expect(system, contains('se zadáním: "vzdát se"'));
      expect(TaskPrompts.pronunciationRequest('give up'), contains('"give up"'));
    });

    test('drillRound asks for new sentences and names those that come back', () {
      final first = TaskPrompts.drillRound(first: true, newSentences: 3);
      expect(first, contains('vysvětli pravidlo'));
      expect(first, contains('stejné pravidlo, počet: 3.'));
      expect(first, isNot(contains('chyboval')));
      expect(first, isNot(contains('nepovedly')));

      final next = TaskPrompts.drillRound(first: false, newSentences: 1, returning: ['4. Mám hlad.', '5. Mám žízeň.']);
      expect(next, contains('pravidlo znovu nevysvětluj'));
      expect(next, contains('stejné pravidlo, počet: 1.'));
      expect(next, endsWith('4. Mám hlad.\n5. Mám žízeň.'));
    });

    test('drillRound explains the rule on one error of the student in every round', () {
      for (final first in [true, false]) {
        final round = TaskPrompts.drillRound(first: first, newSentences: 3, error: '„in YouTube“ → „on YouTube“ (platformy)');
        expect(round, contains('Student v hovoru chyboval: „in YouTube“ → „on YouTube“ (platformy)\n'));
        expect(round, contains('jiná pravidla nepřidávej.'));
        expect(round, contains('o něčem jiném než ta chyba, počet: 3.'));
        expect(round, isNot(contains('znovu nevysvětluj')));
      }
    });

    test('sessionFollowUp includes topic, level, history and the new message', () {
      final prompt = TaskPrompts.sessionFollowUp(
        topic: 'Cestování',
        targetLevel: 'B1',
        conversationHistory: 'Student: Hi\nTudor: Hello!',
        message: 'How are you?',
      );
      expect(prompt, contains('(Cestování)'));
      expect(prompt, contains('Úroveň studenta: B1.'));
      expect(prompt, contains('Student: Hi\nTudor: Hello!'));
      expect(prompt, contains('Nová zpráva od studenta: "How are you?"'));
    });

    test('customScenarioSystem lists recurring errors only when there are some', () {
      final withErrors = TaskPrompts.customScenarioSystem(
        userHint: 'restaurace',
        targetLevel: 'B1',
        recurringErrors: '["členy"]',
      );
      expect(withErrors, contains('POPIS OD STUDENTA: "restaurace"'));
      expect(withErrors, contains('ČASTÉ CHYBY: ["členy"]'));

      for (final empty in [null, '', '[]']) {
        final prompt = TaskPrompts.customScenarioSystem(
          userHint: 'restaurace',
          targetLevel: 'B1',
          recurringErrors: empty,
        );
        expect(prompt, isNot(contains('ČASTÉ CHYBY')), reason: 'recurringErrors = $empty');
      }
    });
  });
}
