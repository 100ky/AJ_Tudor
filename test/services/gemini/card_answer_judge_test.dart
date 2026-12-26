import 'package:aj_tudor/core/gemini_models.dart';
import 'package:aj_tudor/services/gemini/card_answer_judge.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import '../../helpers/fake_gemini.dart';

void main() {
  late MockRestCore rest;

  setUp(() => rest = MockRestCore());

  When<Future<Map<String, dynamic>?>> onDecision() =>
      when(() => rest.createDecision(apiKey: any(named: 'apiKey'), body: any(named: 'body')));

  void choose(String? choice) => onDecision().thenAnswer((_) async => {
        'answers': {
          'answer': {'type': 'choice', 'choice': choice, 'confidence': 0.9},
        },
      });

  Future<CardAnswerVerdict?> judge({String? key = 'test-key', String answer = 'enter into a computer'}) =>
      CardAnswerJudge(key, api: rest).judge(
        czech: 'zadat do počítače',
        english: 'enter into a PC',
        answer: answer,
        sentence: 'They _____ all the data.',
        explanation: 'Pro zadávání dat se používá sloveso enter.',
      );

  test('the choice of the model is the verdict', () async {
    for (final verdict in CardAnswerVerdict.values) {
      choose(verdict.name);
      expect(await judge(), verdict);
    }
  });

  test('the model gets the prompt, the sentence, the solution and the answer', () async {
    choose('correct');
    await judge();

    final body = verify(() => rest.createDecision(apiKey: 'test-key', body: captureAny(named: 'body')))
        .captured
        .single as Map<String, dynamic>;
    expect(body['model'], GeminiModels.decision);
    expect(
      body['input'],
      'Czech prompt: zadat do počítače\n'
      'Sentence with the gap: They _____ all the data.\n'
      'Solution on the card: enter into a PC\n'
      'What the card practises: Pro zadávání dat se používá sloveso enter.\n'
      'Answer of the student: enter into a computer',
    );
    final question = (body['questions'] as Map)['answer'] as Map;
    expect(question['type'], 'choice');
    expect((question['criteria'] as Map).keys, ['correct', 'almost', 'wrong']);
  });

  test('a failure or an unknown choice gives no verdict', () async {
    onDecision().thenThrow(noResponseError(DioExceptionType.receiveTimeout));
    expect(await judge(), isNull);
    onDecision().thenThrow(quotaError(daily: true));
    expect(await judge(), isNull);
    onDecision().thenAnswer((_) async => null);
    expect(await judge(), isNull);
    onDecision().thenAnswer((_) async => {'answers': 'nečekaný tvar'});
    expect(await judge(), isNull);
    choose('something else');
    expect(await judge(), isNull);
    choose(null);
    expect(await judge(), isNull);
  });

  test('without a key or an answer nothing is asked', () async {
    expect(await judge(key: null), isNull);
    expect(await judge(key: ''), isNull);
    expect(await judge(answer: '  '), isNull);
    verifyNever(() => rest.createDecision(apiKey: any(named: 'apiKey'), body: any(named: 'body')));
  });
}
