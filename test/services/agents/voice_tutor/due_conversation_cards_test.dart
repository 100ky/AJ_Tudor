import 'package:aj_tudor/data/database/app_database.dart';
import 'package:aj_tudor/services/agents/voice_tutor/due_conversation_cards.dart';
import 'package:flutter_test/flutter_test.dart';

Flashcard _due(int id, String front, String back, {String? sentence, String type = 'vocabulary'}) => Flashcard(
      id: id,
      frontText: front,
      backText: back,
      explanation: '',
      errorType: type,
      sourceSentence: sentence,
      intervalDays: 1,
      repetitionCount: 0,
      masteryScore: 0,
      nextReviewAt: DateTime(2026, 11, 1),
      createdAt: DateTime(2026, 11, 1),
    );

void main() {
  test('a card brings its English sentence, only when the expression is in it', () {
    final cards = conversationCardsFromDue([
      _due(115, ' záležet na ', 'depend on', sentence: 'It depends on my mood.'),
      // Původní chybná věta studenta: k zadání se nehodí
      _due(153, 'čtyřikrát za rok', 'four times a year', sentence: 'four times by year'),
      _due(9, 'zazimovat', 'winterize', type: 'pronunciation'),
    ]).lessonCards;

    expect(cards.map((c) => (c.id, c.czech, c.sentence)), [
      (115, 'záležet na', 'It depends on my mood.'),
      (153, 'čtyřikrát za rok', null),
    ]);
  });
}
