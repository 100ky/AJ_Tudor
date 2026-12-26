import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:aj_tudor/core/failure.dart';
import 'package:aj_tudor/core/utils/result.dart';
import 'package:aj_tudor/features/chat/word_translation_controller.dart';
import 'package:aj_tudor/services/gemini/translation_service.dart';

class _MockTranslationService extends Mock implements WordTranslationService {}

void main() {
  const sentence = 'The quick fast brown fox jumps over the lazy dog.';

  late _MockTranslationService service;
  late ProviderContainer container;

  setUp(() {
    service = _MockTranslationService();
    var nextCardId = 1;
    when(() => service.saveToFlashcards(
          englishText: any(named: 'englishText'),
          czechText: any(named: 'czechText'),
          contextSentence: any(named: 'contextSentence'),
        )).thenAnswer((_) async => Result.success((id: nextCardId++, isNew: true)));
    when(() => service.removeFromFlashcards(any())).thenAnswer((_) async => const Result.success(null));
    container = ProviderContainer(
      overrides: [wordTranslationServiceProvider.overrideWithValue(service)],
    );
    addTearDown(container.dispose);
  });

  void answer(String text, Result<String> result) {
    when(() => service.translate(text: text, contextSentence: any(named: 'contextSentence')))
        .thenAnswer((_) async => result);
  }

  /// Otevře okno pro [text] a počká na první překlad.
  Future<(WordTranslationController, WordTranslationState Function())> open(String text, {bool byStudent = false}) async {
    final provider = wordTranslationProvider((text: text, sentence: sentence, byStudent: byStudent, position: 0));
    final subscription = container.listen(provider, (_, _) {});
    await pumpEventQueue();
    return (container.read(provider.notifier), subscription.read);
  }

  void verifySaved(String english, String czech) => verify(() => service.saveToFlashcards(
        englishText: english,
        czechText: czech,
        contextSentence: sentence,
      )).called(1);

  void verifyNothingSaved() => verifyNever(() => service.saveToFlashcards(
        englishText: any(named: 'englishText'),
        czechText: any(named: 'czechText'),
        contextSentence: any(named: 'contextSentence'),
      ));

  test('translates the phrase in the context of the sentence and saves it only on request', () async {
    answer('fast', const Result.success('rychlý'));

    final (controller, state) = await open('fast');

    expect(state().translation, 'rychlý');
    expect(state().card, isNull);
    verify(() => service.translate(text: 'fast', contextSentence: sentence)).called(1);
    verifyNothingSaved();

    await controller.saveCard();
    expect(state().card, (id: 1, isNew: true));
    verifySaved('fast', 'rychlý');
  });

  test("a word from the student's own message is translated in context, but saved without the sentence", () async {
    answer('fast', const Result.success('rychlý'));

    final (controller, state) = await open('fast', byStudent: true);
    verify(() => service.translate(text: 'fast', contextSentence: sentence)).called(1);

    // Kartička ukazuje svou větu s mezerou a ve větě studenta můžou být chyby
    await controller.saveCard();
    expect(state().card, isNotNull);
    verify(() => service.saveToFlashcards(englishText: 'fast', czechText: 'rychlý', contextSentence: null)).called(1);
  });

  test('shows why the translation failed and tries again', () async {
    answer('fast', const Result.failure(GeminiFailure('Telefon je bez internetu.')));

    final (controller, state) = await open('fast');
    expect(state().error, 'Překlad se nepodařilo načíst. Telefon je bez internetu.');

    // Text chyby na kartičku nepatří
    await controller.saveCard();
    verifyNothingSaved();

    answer('fast', const Result.success('rychlý'));
    await controller.retry();
    expect(state().error, isNull);
    expect(state().translation, 'rychlý');
  });

  test('an unexpected error ends as a failed translation', () async {
    when(() => service.translate(text: 'fast', contextSentence: any(named: 'contextSentence')))
        .thenAnswer((_) async => throw StateError('boom'));

    final (_, state) = await open('fast');

    expect(state().isLoading, isFalse);
    expect(state().error, 'Překlad se nepodařilo načíst.');
  });

  test('the old translation cannot be saved with a new phrase that failed to translate', () async {
    answer('fast', const Result.success('rychlý'));
    answer('fast brown', const Result.failure(GeminiFailure('Gemini teď neodpovídá.')));

    final (controller, state) = await open('fast');
    await controller.expandRight();

    expect(state().phrase.text, 'fast brown');
    expect(state().translation, isNull);
    await controller.saveCard();
    verifyNothingSaved();
  });

  test('a saved card moves to the expanded phrase', () async {
    answer('fast', const Result.success('rychlý'));
    answer('fast brown', const Result.success('rychlá hnědá'));

    final (controller, state) = await open('fast');
    await controller.saveCard();
    await controller.expandRight();

    expect(state().card, (id: 2, isNew: true));
    // Stará kartička zmizí až po uložení nové
    verifyInOrder([
      () => service.saveToFlashcards(englishText: 'fast', czechText: 'rychlý', contextSentence: sentence),
      () => service.saveToFlashcards(
          englishText: 'fast brown', czechText: 'rychlá hnědá', contextSentence: sentence),
      () => service.removeFromFlashcards(1),
    ]);
  });

  test('a failed translation of the expanded phrase keeps the saved card', () async {
    answer('fast', const Result.success('rychlý'));
    answer('fast brown', const Result.failure(GeminiFailure('Gemini teď neodpovídá.')));

    final (controller, _) = await open('fast');
    await controller.saveCard();
    await controller.expandRight();

    verifyNever(() => service.removeFromFlashcards(any()));
  });

  test('a card that existed before is never deleted', () async {
    answer('fast', const Result.success('rychlý'));
    answer('fast brown', const Result.success('rychlá hnědá'));
    when(() => service.saveToFlashcards(
          englishText: 'fast',
          czechText: any(named: 'czechText'),
          contextSentence: any(named: 'contextSentence'),
        )).thenAnswer((_) async => const Result.success((id: 77, isNew: false)));

    final (controller, state) = await open('fast');
    await controller.saveCard();
    expect(state().card, (id: 77, isNew: false));

    await controller.undoSave();
    expect(state().card, (id: 77, isNew: false));

    await controller.expandRight();
    verifyNever(() => service.removeFromFlashcards(any()));
  });

  test('undo removes the card that the window created', () async {
    answer('fast', const Result.success('rychlý'));

    final (controller, state) = await open('fast');
    await controller.saveCard();
    await controller.undoSave();

    verify(() => service.removeFromFlashcards(1)).called(1);
    expect(state().card, isNull);
    expect(state().translation, 'rychlý');
  });

  test('a whole sentence is not saved by itself, a picked word is', () async {
    answer('quick fast brown fox', const Result.success('rychlá hnědá liška'));
    answer('fox', const Result.success('liška'));

    final (controller, state) = await open('quick fast brown fox');
    expect(state().phrase.isSentence, isTrue);
    verifyNothingSaved();

    await controller.select(state().phrase.singleWords.last, save: true);
    expect(state().phrase.text, 'fox');
    expect(state().card, isNotNull);
    verifySaved('fox', 'liška');
  });

  test('expanding a saved phrase to a whole sentence keeps its card', () async {
    answer('quick fast brown', const Result.success('rychlá hnědá'));
    answer('quick fast brown fox', const Result.success('rychlá hnědá liška'));

    final (controller, state) = await open('quick fast brown');
    await controller.saveCard();
    await controller.expandRight();

    expect(state().phrase.isSentence, isTrue);
    expect(state().card, isNull);
    verifyNever(() => service.removeFromFlashcards(any()));
    verifySaved('quick fast brown', 'rychlá hnědá');
  });

  test('closing the window during the translation does nothing', () async {
    final completer = Completer<Result<String>>();
    when(() => service.translate(text: 'fast', contextSentence: any(named: 'contextSentence')))
        .thenAnswer((_) => completer.future);

    final provider = wordTranslationProvider((text: 'fast', sentence: sentence, byStudent: false, position: 0));
    final subscription = container.listen(provider, (_, _) {});
    expect(subscription.read().isLoading, isTrue);

    subscription.close();
    await pumpEventQueue();
    completer.complete(const Result.success('rychlý'));
    await pumpEventQueue();

    // Znovu otevřené okno začíná překladem od začátku
    expect(container.listen(provider, (_, _) {}).read().isLoading, isTrue);
    await pumpEventQueue();
  });
}
