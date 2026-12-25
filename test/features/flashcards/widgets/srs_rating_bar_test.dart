import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:aj_tudor/data/database/app_database.dart';
import 'package:aj_tudor/data/models/srs_scheduler.dart';
import 'package:aj_tudor/features/flashcards/widgets/srs_rating_bar.dart';

void main() {
  Flashcard card(int intervalDays) {
    final now = DateTime(2026, 12, 25);
    return Flashcard(
      id: 1,
      frontText: 'Zadání',
      backText: 'Answer',
      explanation: '',
      errorType: 'vocabulary',
      intervalDays: intervalDays,
      repetitionCount: 0,
      masteryScore: 0.0,
      nextReviewAt: now,
      createdAt: now,
    );
  }

  /// Termíny pod tlačítky „Znovu“, „Těžké“, „Dobré“ a „Snadné“.
  Future<List<String>> termsFor(WidgetTester tester, Flashcard card) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: SrsRatingBar(card: card, answerScore: null, onRate: (_) {})),
    ));
    return [
      for (final text in tester.widgetList<Text>(find.byType(Text)))
        if (text.data == 'zítra' || text.data!.startsWith('za ')) text.data!,
    ];
  }

  testWidgets('a new card: Easy comes back in four days, not in three', (tester) async {
    expect(await termsFor(tester, card(1)), ['zítra', 'za 2 dny', 'za 2 dny', 'za 4 dny']);
  });

  testWidgets('long intervals are shown with the limits the scheduler applies', (tester) async {
    expect(await termsFor(tester, card(100)), ['zítra', 'za 60 dní', 'za 90 dní', 'za 180 dní']);
  });

  testWidgets('the buttons promise what the scheduler saves', (tester) async {
    for (final interval in [1, 2, 5, 16, 45, 90, 180]) {
      expect(
        await termsFor(tester, card(interval)),
        [for (var rating = 0; rating <= 3; rating++) SrsRatingBar.whenAgain(card(interval).reviewed(rating).intervalDays)],
        reason: 'interval $interval',
      );
    }
  });
}
