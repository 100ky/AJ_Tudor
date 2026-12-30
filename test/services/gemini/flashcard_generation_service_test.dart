import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:aj_tudor/data/database/app_database.dart';
import 'package:aj_tudor/data/models/chat_message.dart';
import 'package:aj_tudor/data/repositories/flashcard_repository.dart';
import 'package:aj_tudor/data/repositories/session_repository.dart';
import 'package:aj_tudor/services/gemini/flashcard_generation_service.dart';
import 'package:aj_tudor/services/gemini/gemini_batch_client.dart';
import 'package:aj_tudor/services/prompt/task_prompts.dart';

class _FakeBatchClient extends GeminiBatchClient {
  final String Function(String prompt) handler;
  _FakeBatchClient(this.handler) : super('dummy_key', models: const ['dummy_model'], task: GeminiTask.short);

  @override
  Future<String> sendMessage(
    String text, {
    List<ChatMessage> history = const [],
    Map<String, dynamic>? responseSchema,
    String? systemPrompt,
  }) async {
    return handler(text);
  }
}

void main() {
  late AppDatabase db;
  late SessionRepository sessionRepo;
  late FlashcardRepository flashcardRepo;
  late FlashcardGenerationService service;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    sessionRepo = SessionRepository(db);
    flashcardRepo = FlashcardRepository(db);
    service = FlashcardGenerationService(sessionRepo, flashcardRepo);
  });

  tearDown(() async {
    await db.close();
  });

  group('FlashcardGenerationService - cards from errors', () {
    test('only a real vocabulary error gets a card, the rest is marked as processed', () async {
      final s = (await sessionRepo.startNewSession()).getOrThrow();

      await sessionRepo.addErrorLog(
        sessionId: s,
        errorType: 'vocabulary',
        userSaid: 'It hangs on my mood',
        correctForm: 'It depends on my mood',
        explanation: 'záležet na = depend on',
      );

      // Chyba jen v gramatice: dřív z ní vznikla kartička s celou větou, teď ji procvičí Dril
      await sessionRepo.addErrorLog(
        sessionId: s,
        errorType: 'grammar',
        userSaid: 'She do not like tea',
        correctForm: 'She does not like tea',
        explanation: '3. os. jednotného čísla',
      );

      // Filtered out: userSaid == correctForm
      await sessionRepo.addErrorLog(
        sessionId: s,
        errorType: 'grammar',
        userSaid: 'Identical sentence',
        correctForm: 'Identical sentence',
        explanation: 'Not an error',
      );

      // Filtered out: tutor monologue / AI phrase
      await sessionRepo.addErrorLog(
        sessionId: s,
        errorType: 'grammar',
        userSaid: 'Wait a minute, as an AI tutor I think...',
        correctForm: 'Wait a minute...',
        explanation: 'Irrelevant',
      );

      final client = _FakeBatchClient((prompt) => prompt.contains('It depends on my mood')
          ? '{"target": "depend on", "czech": "záležet na"}'
          : '{"target": "", "czech": ""}');
      final genRes = await service.generateFlashcardsFromErrors(
        sessionId: s,
        limit: 10,
        geminiClient: client,
      );

      expect(genRes.isSuccess, true);
      expect(genRes.getOrThrow(), 1);

      final cards = await flashcardRepo.getAllFlashcards();
      expect(cards.map((c) => (c.frontText, c.backText)), [('záležet na', 'depend on')]);

      // Error logs should now be marked as inFlashcard = true
      final logs = await sessionRepo.getErrorLogs(s);
      expect(logs.every((l) => l.inFlashcard), true);
    });

    test('when Gemini does not answer, the errors stay for the next time', () async {
      final s = (await sessionRepo.startNewSession()).getOrThrow();
      for (final word in ['mood', 'garden']) {
        await sessionRepo.addErrorLog(
          sessionId: s,
          errorType: 'vocabulary',
          userSaid: 'I said wrong $word',
          correctForm: 'I said $word',
          explanation: 'x',
        );
      }
      var calls = 0;
      final overloaded = _FakeBatchClient((_) {
        calls++;
        throw const GeminiOverloadedException('503');
      });

      final failed = await service.generateFlashcardsFromErrors(sessionId: s, geminiClient: overloaded);
      expect(failed.failureOrNull?.message, 'Gemini teď neodpovídá, zkus to za chvíli.');
      // Druhá chyba by dopadla stejně, na odpověď se znovu nečeká
      expect(calls, 1);

      final noKey = await service.generateFlashcardsFromErrors(sessionId: s, geminiClient: null);
      expect(noKey.isFailure, true);
      expect(await flashcardRepo.getAllFlashcards(), isEmpty);
      expect((await sessionRepo.getErrorLogs(s)).any((l) => l.inFlashcard), false);
    });

    test('an answer that cannot be read is skipped and does not stop the others', () async {
      final s = (await sessionRepo.startNewSession()).getOrThrow();
      for (final word in ['mood', 'garden']) {
        await sessionRepo.addErrorLog(
          sessionId: s,
          errorType: 'vocabulary',
          userSaid: 'I said wrong $word',
          correctForm: 'I said $word',
          explanation: 'x',
        );
      }
      final client = _FakeBatchClient((prompt) =>
          prompt.contains('I said mood') ? 'nesmysl' : '{"target": "garden", "czech": "zahrada"}');

      final result = await service.generateFlashcardsFromErrors(sessionId: s, geminiClient: client);

      expect(result.getOrThrow(), 1);
      expect((await flashcardRepo.getAllFlashcards()).single.backText, 'garden');
      final left = (await sessionRepo.getErrorLogs(s)).where((l) => !l.inFlashcard);
      expect(left.map((l) => l.correctForm), ['I said mood']);
    });

    test('generateFlashcardsFromErrors distills atomic target word/phrase from sentence', () async {
      final s = (await sessionRepo.startNewSession()).getOrThrow();

      await sessionRepo.addErrorLog(
        sessionId: s,
        errorType: 'vocabulary',
        userSaid: 'Running cleans my head',
        correctForm: 'Running clears my head regularly',
        explanation: 'Idiom clear one\'s head',
      );

      final client = _FakeBatchClient((prompt) {
        if (prompt.contains('vyber výraz na kartičku')) {
          return '{"target": "clear one\'s head", "czech": "vyčistit si hlavu"}';
        }
        return 'vyčistit si hlavu';
      });

      final genRes = await service.generateFlashcardsFromErrors(
        sessionId: s,
        geminiClient: client,
      );

      expect(genRes.isSuccess, true);
      expect(genRes.getOrThrow(), 1);

      final cards = await flashcardRepo.getAllFlashcards();
      final card = cards.firstWhere((c) => c.backText == 'clear one\'s head');
      expect(card.frontText, 'vyčistit si hlavu');
      expect(card.sourceSentence, 'Running clears my head regularly');
    });
  });

  group('FlashcardGenerationService - legacy migration & vocabulary', () {
    test('autoMigrateLegacyCardsToCzech translates legacy English questions to Czech', () async {
      // Vložíme starou kartičku s chybnou angličtinou na líci
      await flashcardRepo.addFlashcard(
        frontText: 'Jak opravit / říct: "I have 25 years"?',
        backText: 'I am 25 years old.',
        explanation: 'Věk se váže se slovesem to be.',
        errorType: 'grammar',
        sourceSentence: 'I have 25 years.',
      );

      final fakeClient = _FakeBatchClient((prompt) {
        return 'Je mi 25 let';
      });

      final migratedCount = await service.autoMigrateLegacyCardsToCzech(fakeClient);
      expect(migratedCount, 1);

      final cards = await flashcardRepo.getAllFlashcards();
      expect(cards.first.frontText, 'Je mi 25 let');
    });

    test('autoMigrateLegacyCardsToCzech handles batch JSON translation', () async {
      await flashcardRepo.addFlashcard(
        frontText: 'Jak správně říct: "I have hunger"?',
        backText: 'I am hungry.',
        explanation: 'Hlad se vyjadřuje přídavným jménem hungry.',
        errorType: 'grammar',
        sourceSentence: 'I have hunger.',
      );

      final fakeClient = _FakeBatchClient((prompt) {
        return '[{"id": 1, "czechPrompt": "Mám hlad"}]';
      });

      final count = await service.autoMigrateLegacyCardsToCzech(fakeClient);
      expect(count, 1);

      final cards = await flashcardRepo.getAllFlashcards();
      expect(cards.first.frontText, 'Mám hlad');
    });

    test('autoMigrateLegacyCardsToCzech converts "Jak říct: one months" to Czech', () async {
      await flashcardRepo.addFlashcard(
        frontText: 'Jak říct: "one months"',
        backText: 'one month',
        explanation: 'Použijte jednotné číslo (jeden měsíc).',
        errorType: 'grammar',
        sourceSentence: 'I stayed there for one months.',
      );

      final fakeClient = _FakeBatchClient((prompt) {
        return 'jeden měsíc';
      });

      final count = await service.autoMigrateLegacyCardsToCzech(fakeClient);
      expect(count, 1);

      final cards = await flashcardRepo.getAllFlashcards();
      expect(cards.first.frontText, 'jeden měsíc');
      expect(cards.first.backText, 'one month');
    });
  });

  group('FlashcardGenerationService.translateToCzech', () {
    test('translateToCzech cleans quotes and line breaks from the model output', () async {
      final client = _FakeBatchClient((prompt) => '  "Těším se\nna to"  ');
      expect(await FlashcardGenerationService.translateToCzech(client, 'look forward to'), 'Těším se na to');
    });

    test('translateToCzech returns null for empty or error output', () async {
      expect(await FlashcardGenerationService.translateToCzech(_FakeBatchClient((_) => '  '), 'x'), isNull);
      expect(
        await FlashcardGenerationService.translateToCzech(_FakeBatchClient((_) => '❌ Chyba AI'), 'x'),
        isNull,
      );
    });

    test('translateToCzech sends the shared translation prompt', () async {
      String? sent;
      await FlashcardGenerationService.translateToCzech(
        _FakeBatchClient((prompt) {
          sent = prompt;
          return 'vzdát se';
        }),
        'give up',
      );
      expect(sent, TaskPrompts.translateToCzech('give up'));
    });
  });
}
