import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:aj_tudor/core/config/config_providers.dart';
import 'package:aj_tudor/data/data_providers.dart';
import 'package:aj_tudor/data/database/app_database.dart';
import 'package:aj_tudor/services/gemini/translation_service.dart';
import '../helpers/fake_gemini.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => registerFallbackValue(<String, dynamic>{}));

  group('WordTranslationService Tests', () {
    late ProviderContainer container;
    late WordTranslationService service;

    setUp(() async {
      WordTranslationService.resetState();
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
        ],
      );
      service = container.read(wordTranslationServiceProvider);
    });

    tearDown(() {
      WordTranslationService.resetState();
      container.dispose();
    });

    test('cleanWord strips quotes and punctuation correctly', () {
      expect(WordTranslationService.cleanWord('  "hello",  '), 'hello');
      expect(WordTranslationService.cleanWord('„world!“'), 'world');
      expect(WordTranslationService.cleanWord('(apple)?'), 'apple');
      expect(WordTranslationService.cleanWord('keep in mind'), 'keep in mind');
    });

    test('cleanTranslationText removes tags, markdown and quotes the model added', () {
      expect(WordTranslationService.cleanTranslationText('Jak to, že</code>'), 'Jak to, že');
      expect(WordTranslationService.cleanTranslationText('<b>**pracovat**</b> jako `programátor`'),
          'pracovat jako programátor');
      expect(WordTranslationService.cleanTranslationText('„jablko“\n'), 'jablko');
    });

    test('translations from the disk cache are cleaned when loaded', () async {
      final tempDir = Directory.systemTemp.createTempSync('trans_dirty_');
      final tempFile = File('${tempDir.path}/cache.json');
      await tempFile.writeAsString(jsonEncode({'how does having__': 'Jak to, že</code>'}));
      WordTranslationService.diskCacheFileOverride = tempFile;
      addTearDown(() => tempDir.deleteSync(recursive: true));

      expect((await service.translate(text: 'How does having')).valueOrNull, 'Jak to, že');
    });

    test('an empty input and a missing API key explain why there is no translation', () async {
      expect((await service.translate(text: '   ')).failureOrNull?.message, 'Není co přeložit.');
      expect((await service.translate(text: 'apple')).failureOrNull?.message, 'V nastavení chybí API klíč.');
    });

    test('translate reads pre-existing disk cache and serves translation immediately', () async {
      final tempDir = Directory.systemTemp.createTempSync('trans_test_');
      final tempFile = File('${tempDir.path}/test_translations.json');
      await tempFile.writeAsString(jsonEncode({
        'perseverance__': 'vytrvalost',
        'apple__i ate an apple.': 'jablko',
      }));

      WordTranslationService.diskCacheFileOverride = tempFile;

      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      expect(WordTranslationService.cachedCount, 0);

      // Překlad bez kontextu
      final result1 = await service.translate(text: 'perseverance');
      expect(result1.valueOrNull, 'vytrvalost');
      expect(WordTranslationService.cachedCount, 2);

      // Překlad s kontextem
      final result2 = await service.translate(text: 'apple', contextSentence: 'I ate an apple.');
      expect(result2.valueOrNull, 'jablko');
    });

    test('clearCache clears memory and removes disk cache file', () async {
      final tempDir = Directory.systemTemp.createTempSync('trans_clear_');
      final tempFile = File('${tempDir.path}/cache.json');
      await tempFile.writeAsString(jsonEncode({'hello__': 'ahoj'}));

      WordTranslationService.diskCacheFileOverride = tempFile;

      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      // Načteme do paměti
      final res = await service.translate(text: 'hello');
      expect(res.valueOrNull, 'ahoj');
      expect(WordTranslationService.cachedCount, 1);
      expect(await tempFile.exists(), true);

      // Smažeme cache
      await WordTranslationService.clearCache();
      expect(WordTranslationService.cachedCount, 0);
      expect(await tempFile.exists(), false);
    });

    test('saveToFlashcards keeps the sentence as context, not as the explanation', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final dbContainer = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
          databaseProvider.overrideWithValue(db),
        ],
      );
      addTearDown(dbContainer.dispose);

      final result = await dbContainer.read(wordTranslationServiceProvider).saveToFlashcards(
            englishText: 'pay attention',
            czechText: 'dávat pozor',
            contextSentence: 'You should pay attention to details.',
          );

      expect(result.isSuccess, isTrue);
      final card = await db.select(db.flashcards).getSingle();
      // Vysvetleni doplni az CardExplanationResolver, veta se na rubu neduplikuje
      expect(card.explanation, isEmpty);
      expect(card.sourceSentence, 'You should pay attention to details.');
      expect(result.valueOrNull, (id: card.id, isNew: true));

      // Kartička, která už existuje, se nevytvoří podruhé a volající se to dozví, aby ji
      // vrácení uložení nesmazalo i s postupem učení. Stačí jiný tvar slova.
      final again = await dbContainer.read(wordTranslationServiceProvider).saveToFlashcards(
            englishText: 'paying attention',
            czechText: 'dávající pozor',
          );
      expect(again.valueOrNull, (id: card.id, isNew: false));
      expect(await db.select(db.flashcards).get(), hasLength(1));
    });
  });

  group('WordTranslationService model fallback', () {
    late MockRestCore api;
    late ProviderContainer container;
    late WordTranslationService service;
    late Directory tempDir;

    setUp(() async {
      WordTranslationService.resetState();
      tempDir = Directory.systemTemp.createTempSync('trans_fallback_');
      WordTranslationService.diskCacheFileOverride = File('${tempDir.path}/cache.json');
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      api = MockRestCore();
      container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          apiKeyProvider.overrideWith(FakeApiKeyNotifier.new),
          wordTranslationServiceProvider.overrideWith((ref) => WordTranslationService(ref, api: api)),
        ],
      );
      service = container.read(wordTranslationServiceProvider);
    });

    tearDown(() {
      WordTranslationService.resetState();
      container.dispose();
      tempDir.deleteSync(recursive: true);
    });

    void failWith(DioException error) {
      when(() => api.generateContent(
            apiKey: any(named: 'apiKey'),
            model: any(named: 'model'),
            body: any(named: 'body'),
          )).thenThrow(error);
    }

    VerificationResult verifyCalls() => verify(() => api.generateContent(
          apiKey: any(named: 'apiKey'),
          model: any(named: 'model'),
          body: any(named: 'body'),
        ));

    test('a translation with a stray tag from the model is cleaned', () async {
      when(() => api.generateContent(
            apiKey: any(named: 'apiKey'),
            model: any(named: 'model'),
            body: any(named: 'body'),
          )).thenAnswer((_) async => textResponse('Jak to, že</code>'));

      expect((await service.translate(text: 'How does having')).valueOrNull, 'Jak to, že');

      await WordTranslationService.diskCacheSaved;
      final saved = await WordTranslationService.diskCacheFileOverride!.readAsString();
      expect(saved, isNot(contains('</code>')));
    });

    test('a rejected API key stops after the first model', () async {
      failWith(httpError(401));
      final result = await service.translate(text: 'perseverance');
      expect(result.failureOrNull?.message, contains('odmítlo API klíč'));
      verifyCalls().called(1);
    });

    test('without network it says so and does not ask other models', () async {
      failWith(noResponseError(DioExceptionType.connectionError));
      final result = await service.translate(text: 'perseverance');
      expect(result.failureOrNull?.message, 'Telefon je bez internetu.');
      verifyCalls().called(1);
      // Chyba se do mezipaměti překladů neuloží
      expect(WordTranslationService.cachedCount, 0);
    });

    test('an overloaded model falls back to the next one', () async {
      failWith(httpError(503));
      final result = await service.translate(text: 'perseverance');
      expect(result.failureOrNull?.message, contains('Gemini teď neodpovídá'));
      verifyCalls().called(greaterThan(1));
    });
  });
}
