import 'package:aj_tudor/data/database/app_database.dart';
import 'package:aj_tudor/features/flashcards/card_answer.dart';
import 'package:aj_tudor/features/flashcards/flashcards_controller.dart';
import 'package:aj_tudor/services/gemini/card_answer_judge.dart';
import 'package:aj_tudor/services/gemini/pronunciation_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockPronunciation extends Mock implements PronunciationService {}

class _MockJudge extends Mock implements CardAnswerJudge {}

void main() {
  final now = DateTime(2026, 12, 26);
  final card = Flashcard(
    id: 32,
    frontText: 'počítač',
    backText: 'PC',
    explanation: 'Oprava z konverzace',
    errorType: 'vocabulary',
    sourceSentence: 'The supervisor copied the data from paper to PC.',
    intervalDays: 1,
    repetitionCount: 0,
    masteryScore: 0,
    nextReviewAt: now,
    createdAt: now,
  );

  late _MockPronunciation pronunciation;
  late _MockJudge judge;
  late FlashcardsController controller;

  setUp(() {
    pronunciation = _MockPronunciation();
    judge = _MockJudge();
    final container = ProviderContainer(overrides: [
      pronunciationServiceProvider.overrideWithValue(pronunciation),
      cardAnswerJudgeProvider.overrideWithValue(judge),
    ]);
    addTearDown(container.dispose);
    controller = container.read(flashcardsControllerProvider);
  });

  Future<CardAnswerVerdict?> anyJudgement() => judge.judge(
        czech: any(named: 'czech'),
        english: any(named: 'english'),
        answer: any(named: 'answer'),
        sentence: any(named: 'sentence'),
        explanation: any(named: 'explanation'),
      );

  void heard(String? text, {double score = 0.1}) =>
      when(() => pronunciation.evaluateSpokenAnswer(
            audioBytes: any(named: 'audioBytes'),
            expectedEnglish: any(named: 'expectedEnglish'),
            promptContext: any(named: 'promptContext'),
          )).thenAnswer((_) async => text == null
          ? null
          : PronunciationAnalysis(
              referenceText: card.backText,
              transcribedText: text,
              overallScore: score,
              words: const [],
              feedback: '',
            ));

  Future<({PronunciationAnalysis? pronunciation, CardAnswer? otherWords})> speak() =>
      controller.evaluateSpeech(audio: const [1, 2], card: card, prompt: 'počítač');

  test('a spoken synonym is a correct answer, its low pronunciation score is dropped', () async {
    heard('Computer.');
    when(anyJudgement).thenAnswer((_) async => CardAnswerVerdict.correct);

    final (pronunciation: analysis, :otherWords) = await speak();
    expect(analysis, isNull);
    expect(otherWords?.text, 'Computer.');
    expect(otherWords?.result, AnswerResult.correct);

    // Zástupné vysvětlení se neposílá, věta jen s mezerou
    verify(() => judge.judge(
          czech: 'počítač',
          english: 'PC',
          answer: 'Computer.',
          sentence: 'The supervisor copied the data from paper to _____.',
          explanation: null,
        )).called(1);
  });

  test('the expression from the card keeps its pronunciation score and is not judged', () async {
    heard('PC', score: 0.92);

    final (pronunciation: analysis, :otherWords) = await speak();
    expect(analysis?.overallScore, 0.92);
    expect(otherWords, isNull);
    verifyNever(anyJudgement);
  });

  test('a wrong or unverified spoken answer keeps the pronunciation result', () async {
    heard('Paper.');
    for (final verdict in [CardAnswerVerdict.wrong, CardAnswerVerdict.almost, null]) {
      when(anyJudgement).thenAnswer((_) async => verdict);
      final (pronunciation: analysis, :otherWords) = await speak();
      expect(analysis?.transcribedText, 'Paper.', reason: '$verdict');
      expect(otherWords, isNull, reason: '$verdict');
    }
  });

  test('without a pronunciation result there is nothing to judge', () async {
    heard(null);
    expect(await speak(), (pronunciation: null, otherWords: null));
    verifyNever(anyJudgement);
  });
}
