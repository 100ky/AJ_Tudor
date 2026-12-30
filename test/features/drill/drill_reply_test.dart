import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:aj_tudor/features/drill/drill_reply.dart';

void main() {
  group('DrillReply', () {
    test('reads the text, the results and the new sentences', () {
      final reply = DrillReply.parse(
          '{"reply": " Správně! ", "results": ['
          '{"sentence": 1, "student": "I am hungry.", "mistake": "", "verdict": "right"}, '
          '{"sentence": 2, "student": "It depends on the wether.", "mistake": "překlep", "verdict": "typo"}, '
          '{"sentence": 3, "student": "I was on a concert.", "mistake": "předložka at", "verdict": "wrong"}], '
          '"newSentences": []}');

      expect(reply.text, 'Správně!');
      expect(reply.results, {1: true, 2: true, 3: false});
      expect(reply.newSentences, isEmpty);

      final round = DrillReply.parse('{"results": [], "reply": "Pravidlo.", '
          '"newSentences": [{"english": "I am hungry.", "czech": "Mám hlad."}]}');
      expect(round.newSentences, ['Mám hlad.']);
    });

    test('sentences the model adds after a translation are ignored, the next round belongs to the app', () {
      const raw = '{"results": [{"sentence": 3, "student": "I ate.", "mistake": "", "verdict": "right"}], '
          '"reply": "Výborně!", "newSentences": [{"english": "I am hungry.", "czech": "Mám hlad."}]}';

      final reply = DrillReply.parse(raw);
      expect(reply.newSentences, isEmpty);
      // Ani model si nesmí myslet, že je zadal
      expect(reply.forModel, isNot(contains('Mám hlad.')));

      // O věty v novém kole si řekla aplikace, i kdyby k nim model přidal výsledky z minula
      final round = DrillReply.parse(raw, newRound: true);
      expect(round.newSentences, ['Mám hlad.']);
      expect(round.forModel, contains('Mám hlad.'));
    });

    test('drops the numbers the model adds to the sentences, but not those inside them', () {
      final reply = DrillReply.parse('{"reply": "", "results": [], "newSentences": '
          '[{"czech": "1. Mám hlad."}, {"czech": "2) Mám žízeň."}, {"czech": " "}, {"czech": "3 roky tu bydlím."}]}');
      expect(reply.newSentences, ['Mám hlad.', 'Mám žízeň.', '3 roky tu bydlím.']);
    });

    test('survives missing and malformed fields', () {
      final reply = DrillReply.parse('{"reply": "Ahoj", "results": [{"sentence": "první"}, {"sentence": 1}, 5], "newSentences": null}');
      expect(reply.text, 'Ahoj');
      expect(reply.results, isEmpty);
      expect(reply.newSentences, isEmpty);
      // Angličtinu bez českého zadání student dostat nesmí
      expect(DrillReply.parse('{"reply": "Ahoj", "newSentences": [{"english": "I am hungry."}, 5]}').newSentences, isEmpty);
    });

    test('the model does not get its own solutions back', () {
      final reply = DrillReply.parse('{"results": [], "reply": "Pravidlo.", '
          '"newSentences": [{"english": "The train leaves at eight.", "czech": "Vlak odjíždí v osm."}]}');
      expect(jsonDecode(reply.forModel), {
        'results': <Object>[],
        'reply': 'Pravidlo.',
        'newSentences': [
          {'czech': 'Vlak odjíždí v osm.'},
        ],
      });
    });

    test('an answer without content is an error', () {
      for (final raw in ['Neplatný API klíč.', '["Ahoj"]', '{"reply": "", "results": [], "newSentences": []}', '{"reply": "Uř']) {
        expect(() => DrillReply.parse(raw), throwsFormatException, reason: raw);
      }
    });
  });
}
