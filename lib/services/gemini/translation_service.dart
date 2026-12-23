import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../../core/constants/gemini_models.dart';
import '../../core/utils/logger.dart';
import '../../core/utils/result.dart';
import '../../core/error/error_handling.dart';
import '../../core/config/config_providers.dart';
import '../../data/data_providers.dart';
import '../prompt/task_prompts.dart';
import 'gemini_rest_core.dart';
import 'model_waterfall.dart';

/// Kartička, na které je uložená fráze. [isNew] je false, když stejná nebo skoro stejná
/// kartička existovala už dřív: ta má svůj postup učení a vrácení uložení ji smazat nesmí.
typedef SavedFlashcard = ({int id, bool isNew});

/// Služba pro bleskový kontextový překlad slov a frází a jejich uložení do Smart Flashcards.
class WordTranslationService {
  final Ref _ref;
  final GeminiRestCore _api;

  /// Dočasná paměťová mezipaměť (anglický výraz + kontext -> český překlad)
  static final Map<String, String> _translationCache = {};

  static final ModelWaterfall _waterfall =
      ModelWaterfall('Překlad', overloadCooldown: const Duration(minutes: 2));

  /// Příznak, zda již byla načtena disková mezipaměť
  static bool _diskCacheLoaded = false;

  /// Volitelné přepsání souboru mezipaměti (pro testy)
  static File? diskCacheFileOverride;

  /// Poslední zápis mezipaměti na disk (běží na pozadí, testy na něj čekají přes [diskCacheSaved]).
  static Future<void>? _pendingDiskSave;

  /// Dokončí se, až doběhne poslední zápis mezipaměti na disk.
  static Future<void> get diskCacheSaved => _pendingDiskSave ?? Future.value();

  /// [api] lze v testech nahradit vlastním REST jádrem.
  WordTranslationService(this._ref, {GeminiRestCore? api})
      : _api = api ??
            GeminiRestCore(
              // Prodlouženo pro případ občasných prodlev (4 s receiveTimeout bylo málo a způsobovalo kaskády fallbacků)
              connectTimeout: const Duration(seconds: 5),
              receiveTimeout: const Duration(seconds: 10),
            );

  /// Počet položek v paměťové mezipaměti překladů.
  static int get cachedCount => _translationCache.length;

  /// Resetuje mezipaměť (pro testování a debug).
  static void resetState() {
    _translationCache.clear();
    _waterfall.reset();
    _diskCacheLoaded = false;
    diskCacheFileOverride = null;
  }

  /// Získá referenci na soubor diskové mezipaměti.
  static Future<File?> _getCacheFile() async {
    if (diskCacheFileOverride != null) return diskCacheFileOverride;
    try {
      final appDir = await getApplicationDocumentsDirectory();
      return File(p.join(appDir.path, 'aj_tudor_translations_cache.json'));
    } catch (e) {
      L.w('WordTranslationService: Nepodařilo se získat soubor pro diskovou mezipaměť: $e');
      return null;
    }
  }

  /// Načte data z diskové mezipaměti do paměti (pokud ještě nebyla načtena).
  static Future<void> _ensureDiskCacheLoaded() async {
    if (_diskCacheLoaded) return;
    _diskCacheLoaded = true;
    try {
      final file = await _getCacheFile();
      if (file != null && await file.exists()) {
        final content = await file.readAsString();
        final Map<String, dynamic> jsonMap = jsonDecode(content);
        for (final entry in jsonMap.entries) {
          // Starší záznamy mohly uložit i zbytky formátování z odpovědi modelu
          final value = entry.value is String ? cleanTranslationText(entry.value as String) : '';
          if (value.isNotEmpty) {
            _translationCache[entry.key] = value;
          }
        }
        L.i('WordTranslationService: Načteno ${_translationCache.length} překladů z diskové mezipaměti.');
      }
    } catch (e) {
      L.w('WordTranslationService: Chyba při načítání diskové mezipaměti překladů: $e');
    }
  }

  /// Uloží celou mezipaměť překladů na disk.
  static Future<void> _saveDiskCache() async {
    try {
      final file = await _getCacheFile();
      if (file == null) return;
      final jsonString = jsonEncode(_translationCache);
      await file.writeAsString(jsonString, flush: true);
    } catch (e) {
      L.w('WordTranslationService: Chyba při ukládání překladů na disk: $e');
    }
  }

  /// Vymaže paměťovou i diskovou mezipaměť překladů.
  static Future<void> clearCache() async {
    _translationCache.clear();
    _diskCacheLoaded = false;
    try {
      final file = await _getCacheFile();
      if (file != null && await file.exists()) {
        await file.delete();
      }
    } catch (e) {
      L.w('WordTranslationService: Chyba při mazání souboru mezipaměti překladů: $e');
    }
  }

  /// Odstraní z překladu od modelu uvozovky, HTML/XML tagy (např. `</code>`) a markdown
  /// (`**`, `*`, `` ` ``), které model občas přidá, a sjednotí mezery do jednoho řádku.
  static String cleanTranslationText(String raw) =>
      stripModelFormatting(raw.replaceAll(RegExp(r'["„“”]'), ''));

  /// Vyčistí interpunkci a bílé znaky ze začátku a konce slova/fráze
  static String cleanWord(String input) {
    return input
        .replaceAll(RegExp(r"^[\s.,!?;:()„“”'\x22]+|[\s.,!?;:()„“”'\x22]+$"), '')
        .trim();
  }

  /// Přeloží slovo nebo frázi do češtiny v kontextu celé věty.
  ///
  /// Když se překlad nepovede, vrátí [GeminiFailure] s důvodem pro studenta. Dřív se vracel
  /// text chyby jako překlad a „Chyba sítě (bez internetu)“ šla uložit na kartičku.
  Future<Result<String>> translate({
    required String text,
    String? contextSentence,
  }) async {
    final cleaned = cleanWord(text);
    if (cleaned.isEmpty) return const Result.failure(GeminiFailure('Není co přeložit.'));

    await _ensureDiskCacheLoaded();

    final cacheKey = '${cleaned.toLowerCase()}__${contextSentence?.trim().toLowerCase() ?? ''}';
    final cached = _translationCache[cacheKey];
    if (cached != null) return Result.success(cached);

    final apiKey = _ref.read(apiKeyProvider);
    if (apiKey == null || apiKey.isEmpty) {
      return const Result.failure(GeminiFailure('V nastavení chybí API klíč.'));
    }

    final stopwatch = Stopwatch()..start();

    // Stručný, lehký prompt (bez mohutného systémového promptu tutora)
    final requestBody = <String, dynamic>{
      'system_instruction': {
        'parts': [
          {'text': TaskPrompts.wordTranslationSystem}
        ]
      },
      'contents': [
        {
          'role': 'user',
          'parts': [
            {
              'text': TaskPrompts.wordTranslationRequest(
                word: cleaned,
                contextSentence: contextSentence,
              )
            }
          ]
        }
      ],
    };

    final result = await _waterfall.run(GeminiModels.interactive, (model) async {
      final data = await _api.generateContent(apiKey: apiKey, model: model, body: requestBody);
      final translation = cleanTranslationText(GeminiRestCore.extractText(data) ?? '');
      return translation.isEmpty || translation.startsWith('❌') ? null : translation;
    });

    switch (result) {
      case ModelAnswer(value: final translation, :final model):
        _translationCache[cacheKey] = translation;
        unawaited(_pendingDiskSave = _saveDiskCache());
        L.i('Bleskový překlad "$cleaned" -> "$translation" ($model, ${stopwatch.elapsedMilliseconds}ms)');
        return Result.success(translation);
      case NoModelAnswer(:final reason):
        return Result.failure(GeminiFailure(switch (reason) {
          NoAnswerReason.rejectedKey => 'Gemini odmítlo API klíč. Zkontroluj ho v nastavení.',
          NoAnswerReason.offline => 'Telefon je bez internetu.',
          NoAnswerReason.exhausted => 'Gemini teď neodpovídá. Zkus to za chvíli.',
        }));
    }
  }

  /// Uloží výraz do stávajícího systému Flashcards a aktualizuje slovní zásobu v profilu studenta.
  Future<Result<SavedFlashcard>> saveToFlashcards({
    required String englishText,
    required String czechText,
    String? contextSentence,
  }) async {
    final cleanedEn = cleanWord(englishText);
    final cleanedCs = czechText.trim();

    if (cleanedEn.isEmpty || cleanedCs.isEmpty) {
      return Result.failure(DatabaseFailure('Prázdné slovo nebo překlad.'));
    }

    try {
      final flashcardRepo = _ref.read(flashcardRepositoryProvider);
      final profileRepo = _ref.read(profileRepositoryProvider);

      final SavedFlashcard card;
      final existing = await flashcardRepo.findSameCard(cleanedEn);
      if (existing != null) {
        card = (id: existing.id, isNew: false);
      } else {
        // Vysvětlení výrazu doplní CardExplanationResolver při opakování; věta je v sourceSentence
        final added = await flashcardRepo.addFlashcard(
          frontText: cleanedCs,
          backText: cleanedEn,
          explanation: '',
          errorType: 'vocabulary',
          sourceSentence: contextSentence,
        );
        card = (id: added.getOrThrow(), isNew: true);
      }

      // Aktualizujeme slovní zásobu v profilu studenta, aby tutor věděl, co se student učí
      try {
        await profileRepo.updateUserVocabulary([cleanedEn]);
      } catch (_) {}

      return Result.success(card);
    } catch (e, stack) {
      L.e('Chyba při ukládání do flashcards', e, stack);
      return Result.failure(DatabaseFailure('Nepodařilo se uložit do kartiček.'));
    }
  }

  /// Odstraní kartičku, kterou právě vytvořil [saveToFlashcards] (vrácení uložení).
  Future<Result<void>> removeFromFlashcards(int flashcardId) async {
    try {
      return await _ref.read(flashcardRepositoryProvider).deleteFlashcard(flashcardId);
    } catch (e, stack) {
      L.e('Chyba při mazání kartičky #$flashcardId', e, stack);
      return Result.failure(DatabaseFailure('Nepodařilo se odebrat kartičku.'));
    }
  }
}

/// Provider pro přístup k překladové službě
final wordTranslationServiceProvider = Provider<WordTranslationService>((ref) {
  return WordTranslationService(ref);
});
