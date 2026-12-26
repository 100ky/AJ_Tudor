import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/failure.dart';
import '../../core/utils/logger.dart';
import '../../core/utils/result.dart';
import '../../data/data_providers.dart';
import '../../data/database/app_database.dart';
import '../../data/repositories/flashcard_repository.dart';
import '../../data/repositories/session_repository.dart';
import '../agents/voice_tutor/conversation_cards.dart';
import 'gemini_batch_client.dart';
import 'gemini_json.dart';
import 'gemini_rest_core.dart';
import '../prompt/task_prompts.dart';

/// Tvorba a údržba kartiček pomocí AI: kartičky z chyb studenta, překlad starých
/// anglických zadání do češtiny a vysvětlení výrazů.
class FlashcardGenerationService {
  final SessionRepository _sessions;
  final FlashcardRepository _flashcards;

  FlashcardGenerationService(this._sessions, this._flashcards);

  /// Kratke ceske vysvetleni vyrazu [english] pro rub karticky, volitelne v kontextu vety.
  ///
  /// Vrati null, pokud model nevratil pouzitelny text; chyby volani propadaji dal.
  static Future<String?> explainExpression(
    GeminiBatchClient geminiClient, {
    required String english,
    required String czech,
    String? sentence,
  }) async {
    final raw = await geminiClient.sendMessage(
      TaskPrompts.explainExpression(english: english, czech: czech, sentence: sentence),
    );
    final clean = stripModelFormatting(raw);
    return (clean.isNotEmpty && !clean.startsWith('❌')) ? clean : null;
  }

  /// Přeloží anglickou větu/frázi do přirozené češtiny pro líc kartičky.
  ///
  /// Vrátí null, pokud model nevrátil použitelný překlad; chyby volání propadají dál.
  static Future<String?> translateToCzech(GeminiBatchClient geminiClient, String english) async {
    final raw = await geminiClient.sendMessage(TaskPrompts.translateToCzech(english));
    final clean = raw.trim().replaceAll('"', '').replaceAll('\n', ' ');
    return (clean.isNotEmpty && !clean.startsWith('❌')) ? clean : null;
  }

  /// Vytvoří kartičky z chyb, které ještě kartičku nemají, a vrátí jejich počet.
  ///
  /// Výraz v základním tvaru vybere [geminiClient] z opravené věty. Chyba jen v gramatice
  /// kartičku nedostane, procvičí ji Dril. Dřív z ní vznikla kartička s celou větou.
  /// [sessionId] omezí výběr na jednu lekci, [limit] je nejvyšší počet nových kartiček.
  Future<Result<int>> generateFlashcardsFromErrors({
    required GeminiBatchClient? geminiClient,
    int? sessionId,
    int limit = 15,
  }) async {
    if (geminiClient == null) {
      return Result.failure(const GeminiFailure('Kartičky z chyb připravuje Gemini, chybí API klíč.'));
    }
    try {
      // 1. Získáme dosud nezpracované chyby z databáze
      final allErrors = await _sessions.getErrorLogsWithoutFlashcard(sessionId: sessionId);
      if (allErrors.isEmpty) {
        return Result.success(0);
      }

      // 2. Načteme existující kartičky pro kontrolu duplicit (podle sourceSentence nebo backText)
      final existingCards = await _flashcards.getAllFlashcards();
      final existingBackTexts = existingCards.map((c) => c.backText.trim().toLowerCase()).toSet();
      final existingSources = existingCards.map((c) => (c.sourceSentence ?? '').trim().toLowerCase()).where((s) => s.isNotEmpty).toSet();
      final existingErrorLogIds = existingCards.map((c) => c.errorLogId).whereType<int>().toSet();

      int createdCount = 0;
      Object? callError;
      final seenNewPhrases = <String>{};

      for (final err in allErrors) {
        if (createdCount >= limit) break;

        final userSaid = err.userSaid.trim();
        final correctForm = err.correctForm.trim();
        if (userSaid.isEmpty || correctForm.isEmpty) {
          await _sessions.markErrorLogInFlashcard(err.id);
          continue;
        }

        final lowerSaid = userSaid.toLowerCase();
        final lowerCorrect = correctForm.toLowerCase();

        // Filtrování nesmyslných chyb (např. tutorovy monology, systémové hlášky nebo příliš dlouhé texty)
        if (correctForm.length > 120 ||
            userSaid.length > 150 ||
            lowerSaid == lowerCorrect ||
            lowerSaid.startsWith('hmm') ||
            lowerSaid.contains('wait a minute') ||
            lowerSaid.contains('translation task') ||
            lowerSaid.contains('my friend') ||
            lowerSaid.contains('soustředit na naši') ||
            lowerSaid.contains('nepřepínej') ||
            lowerSaid.contains('how is your day') ||
            lowerCorrect.contains('soustředit na naši') ||
            lowerSaid.contains('as an ai')) {
          await _sessions.markErrorLogInFlashcard(err.id);
          continue;
        }

        // Přeskočit pokud už tato fráze nebo chyba v kartičkách existuje
        if (existingErrorLogIds.contains(err.id) ||
            existingBackTexts.contains(lowerCorrect) ||
            existingSources.contains(lowerSaid) ||
            seenNewPhrases.contains(lowerCorrect)) {
          // Synchronizujeme inFlashcard příznak
          await _sessions.markErrorLogInFlashcard(err.id);
          continue;
        }

        seenNewPhrases.add(lowerCorrect);

        final ({String english, String czech})? card;
        try {
          card = await _cardFromError(geminiClient, err);
        } on FormatException catch (e) {
          L.w('Kartička z chyby "$userSaid" nevznikla, odpověď se nedá přečíst: $e');
          continue;
        } catch (e) {
          // Další chyby by dopadly stejně. Nezpracované zůstanou na příště.
          L.w('Kartičky z chyb: Gemini neodpovědělo: $e');
          callError = e;
          break;
        }
        if (card == null) {
          await _sessions.markErrorLogInFlashcard(err.id);
          continue;
        }

        final cardRes = await _flashcards.addFlashcard(
          frontText: card.czech,
          backText: card.english,
          explanation: err.explanation.isNotEmpty ? err.explanation : 'Oprava chyby z konverzace',
          errorType: err.errorType,
          sourceSentence: correctForm,
          errorLogId: err.id,
        );

        if (cardRes.isSuccess) {
          createdCount++;
          await _sessions.markErrorLogInFlashcard(err.id);
        }
      }

      if (createdCount == 0 && callError != null) {
        return Result.failure(const GeminiFailure('Gemini teď neodpovídá, zkus to za chvíli.'));
      }
      L.i('Úspěšně vygenerováno $createdCount kartiček z chyb.');
      return Result.success(createdCount);
    } catch (e, stack) {
      L.e('Chyba při hromadném generování kartiček z chyb', e, stack);
      return Result.failure(DatabaseFailure('Nepodařilo se vygenerovat kartičky z chyb.'));
    }
  }

  /// Výraz na kartičku z opravené věty chyby [error]. Null, když je chyba jen v gramatice.
  /// Chyby volání i nečitelná odpověď (FormatException) propadají dál.
  static Future<({String english, String czech})?> _cardFromError(GeminiBatchClient geminiClient, ErrorLog error) async {
    final data = decodeModelJson(await geminiClient.sendMessage(TaskPrompts.extractTargetPhrase(
      correctForm: error.correctForm.trim(),
      userSaid: error.userSaid.trim(),
      explanation: error.explanation,
    )));
    if (data is! Map) throw FormatException('Odpověď není objekt', data);
    final english = data['target']?.toString().trim() ?? '';
    final czech = data['czech']?.toString().trim() ?? '';
    return czech.isNotEmpty && ConversationCards.isCardTarget(english) ? (english: english, czech: czech) : null;
  }

  /// Automaticky přeloží a opraví staré kartičky se zadáním v chybné angličtině do přirozené češtiny.
  Future<int> autoMigrateLegacyCardsToCzech(GeminiBatchClient geminiClient) async {
    try {
      final allCards = await _flashcards.getAllFlashcards();
      final legacyCards = allCards.where((c) {
        return FlashcardRepository.isLegacyOrEnglishFront(
          c.frontText,
          backText: c.backText,
          sourceSentence: c.sourceSentence,
        );
      }).toList();

      if (legacyCards.isEmpty) return 0;

      int migrated = 0;

      // Pokus o dávkový překlad všech starých kartiček v 1 rychlém JSON dotazu
      try {
        final batchList = legacyCards.map((c) => {
          'id': c.id,
          'english': c.backText,
        }).toList();

        final response = await geminiClient.sendMessage(
          TaskPrompts.batchTranslateCardsToCzech(batchList),
        );
        final dynamic decoded = decodeModelJson(response);
        if (decoded is List) {
          for (var item in decoded) {
            if (item is Map && item['id'] != null && item['czechPrompt'] != null) {
              final id = int.tryParse(item['id'].toString());
              final czech = item['czechPrompt'].toString().trim().replaceAll('"', '');
              if (id != null && czech.isNotEmpty && !czech.startsWith('❌')) {
                await _flashcards.updateFlashcardFrontText(id, czech);
                migrated++;
              }
            }
          }
        }
      } catch (batchErr) {
        L.w('Dávkový překlad kartiček selhal, zkouším jednotlivě: $batchErr');
      }

      // Pokud dávkový překlad selhal nebo nezpracoval vše, zpracujeme zbývající jednotlivě
      if (migrated < legacyCards.length) {
        final currentCards = await _flashcards.getAllFlashcards();
        final remainingCards = currentCards.where((c) {
          return FlashcardRepository.isLegacyOrEnglishFront(
            c.frontText,
            backText: c.backText,
            sourceSentence: c.sourceSentence,
          );
        }).toList();

        for (final card in remainingCards) {
          try {
            // Nejprve zkusíme okamžitou extrakci z vysvětlení
            final extracted = FlashcardRepository.extractCzechFromExplanation(card.explanation);
            if (extracted != null && extracted.isNotEmpty) {
              await _flashcards.updateFlashcardFrontText(card.id, extracted);
              migrated++;
              continue;
            }

            final czech = await translateToCzech(geminiClient, card.backText);
            if (czech != null) {
              await _flashcards.updateFlashcardFrontText(card.id, czech);
              migrated++;
            }
          } catch (e) {
            L.w('Chyba při migraci kartičky #${card.id}: $e');
          }
        }
      }

      if (migrated > 0) {
        L.i('Úspěšně migrováno $migrated starých kartiček na české zadání.');
      }
      return migrated;
    } catch (e, stack) {
      L.e('Chyba při migraci kartiček', e, stack);
      return 0;
    }
  }
}

/// Poskytuje [FlashcardGenerationService] nad repozitáři aplikace.
final flashcardGenerationServiceProvider = Provider<FlashcardGenerationService>((ref) {
  return FlashcardGenerationService(
    ref.watch(sessionRepositoryProvider),
    ref.watch(flashcardRepositoryProvider),
  );
});
