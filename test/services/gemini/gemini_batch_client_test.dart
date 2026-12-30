import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:aj_tudor/core/config_providers.dart';
import 'package:aj_tudor/core/gemini_models.dart';
import 'package:aj_tudor/data/models/chat_message.dart';
import 'package:aj_tudor/services/gemini/gemini_batch_client.dart';
import 'package:aj_tudor/services/gemini/gemini_providers.dart';
import 'package:aj_tudor/services/gemini/gemini_rest_core.dart';
import '../../helpers/fake_gemini.dart';

/// REST jádro, které na síť nic neposílá: odpovídá [reply] a pamatuje si dotazy.
class _FakeRestCore implements GeminiRestCore {
  /// Odpověď modelu, nebo chyba, kterou vyhodí.
  FutureOr<Map<String, dynamic>?> Function(String model) reply = (model) => textResponse('odpověď $model');

  final List<String> models = [];
  final List<Map<String, dynamic>> bodies = [];

  @override
  Future<Map<String, dynamic>?> generateContent({
    required String apiKey,
    required String model,
    required Map<String, dynamic> body,
    Duration? sendTimeout,
    Duration? receiveTimeout,
  }) async {
    models.add(model);
    bodies.add(body);
    return reply(model);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _FakeRestCore api;

  setUp(() {
    GeminiBatchClient.resetState();
    api = _FakeRestCore();
  });
  tearDown(GeminiBatchClient.resetState);

  GeminiBatchClient client(GeminiTask task, {List<String> models = const ['a', 'b', 'c']}) =>
      GeminiBatchClient('test-key', models: models, task: task, api: api);

  group('GeminiBatchClient', () {
    test('sends the text, the system prompt and the JSON schema to the main model', () async {
      final answer = await client(GeminiTask.short).sendMessage(
        'Ahoj',
        systemPrompt: 'Jsi tutor.',
        responseSchema: {'type': 'OBJECT'},
      );

      expect(answer, 'odpověď a');
      expect(api.models, ['a']);
      expect(api.bodies.single, {
        'system_instruction': {
          'parts': [
            {'text': 'Jsi tutor.'}
          ]
        },
        'contents': [
          {
            'role': 'user',
            'parts': [
              {'text': 'Ahoj'}
            ]
          }
        ],
        'generationConfig': {
          'responseMimeType': 'application/json',
          'responseSchema': {'type': 'OBJECT'},
        },
      });
    });

    test('a plain question sends no empty settings', () async {
      await client(GeminiTask.short).sendMessage('Ahoj');
      expect(api.bodies.single.keys, ['contents']);
    });

    test('the whole conversation goes to the server, not only the last message', () async {
      await client(GeminiTask.short).sendMessage(
        'I am hungry.',
        history: [
          ChatMessage('Začni dril.', isUser: true),
          ChatMessage('Přelož: Mám hlad.', isUser: false),
        ],
      );

      expect(api.bodies.single['contents'], [
        {
          'role': 'user',
          'parts': [
            {'text': 'Začni dril.'}
          ]
        },
        {
          'role': 'model',
          'parts': [
            {'text': 'Přelož: Mám hlad.'}
          ]
        },
        {
          'role': 'user',
          'parts': [
            {'text': 'I am hungry.'}
          ]
        },
      ]);
    });

    test('an overloaded model is replaced by the next one', () async {
      api.reply = (model) => model == 'a' ? throw httpError(503) : textResponse('odpověď $model');

      expect(await client(GeminiTask.long).sendMessage('Ahoj'), 'odpověď b');
      expect(api.models, ['a', 'b']);
    });

    test('a short task starts with the last working model, the others always with the main one', () async {
      api.reply = (model) => model == 'a' ? throw httpError(503) : textResponse('odpověď $model');
      await client(GeminiTask.short).sendMessage('Ahoj');
      // Model a se mezitím vzpamatoval: odpověděl jiné úloze
      api.reply = (model) => textResponse('odpověď $model');
      await client(GeminiTask.short, models: ['a']).sendMessage('Ahoj');

      api.models.clear();
      await client(GeminiTask.short).sendMessage('Ahoj');
      await client(GeminiTask.interactive).sendMessage('Ahoj');
      await client(GeminiTask.long).sendMessage('Ahoj');
      expect(api.models, ['b', 'a', 'a']);
    });

    test('the model picked in settings is used even after another model answered another task', () async {
      // Režisér běží jen na b (flash-lite), chat má v nastavení vybraný model a
      await client(GeminiTask.long, models: ['b']).sendMessage('Porad tutorovi.');
      await client(GeminiTask.short, models: ['a', 'b']).sendMessage('Ahoj');
      // Student v nastavení přepne na b
      await client(GeminiTask.short, models: ['b', 'a']).sendMessage('Ahoj');

      expect(api.models, ['b', 'a', 'b']);
    });

    test('a rejected key is explained to the student', () async {
      api.reply = (_) => throw httpError(401);

      expect(await client(GeminiTask.short).sendMessage('Ahoj'), contains('Neplatný API klíč'));
      expect(api.models, ['a']);
    });

    test('without network it says so and keeps the main model for the next try', () async {
      api.reply = (_) => throw noResponseError(DioExceptionType.connectionError);
      await expectLater(client(GeminiTask.long).sendMessage('Ahoj'), throwsA(isA<GeminiNetworkException>()));

      api
        ..reply = ((model) => textResponse('odpověď $model'))
        ..models.clear();
      expect(await client(GeminiTask.long).sendMessage('Ahoj'), 'odpověď a');
    });

    test('when every model is overloaded, the caller can try later', () async {
      api.reply = (_) => throw httpError(503, data: {
            'error': {'message': 'The model is overloaded.'}
          });

      await expectLater(
        client(GeminiTask.long).sendMessage('Ahoj'),
        throwsA(isA<GeminiOverloadedException>().having((e) => e.lastError, 'lastError', 'The model is overloaded.')),
      );
      expect(api.models, ['a', 'b', 'c']);
    });

    test('a bad request and an empty answer are not repeated on other models', () async {
      final badRequest = httpError(400);
      api.reply = (_) => throw badRequest;
      await expectLater(client(GeminiTask.long).sendMessage('Ahoj'), throwsA(badRequest));

      api.reply = (_) => {'candidates': <Object>[]};
      await expectLater(client(GeminiTask.long).sendMessage('Ahoj'), throwsException);
      expect(api.models, ['a', 'a']);
    });

    testWidgets('a stuck connection is given up after the time limit and the next model answers', (tester) async {
      // Celkový limit hlídá časovač, ne Dio. Dřív jeho vypršení rozbor lekce rovnou ukončilo.
      api.reply = (model) => model == 'a' ? Completer<Map<String, dynamic>>().future : textResponse('odpověď $model');

      String? answer;
      unawaited(client(GeminiTask.long).sendMessage('Ahoj').then((text) => answer = text));

      await tester.pump(GeminiTask.long.receiveTimeout);
      expect(api.models, ['a']);
      await tester.pump(const Duration(seconds: 10));
      await tester.pump();
      expect(api.models, ['a', 'b']);
      expect(answer, 'odpověď b');
    });

    test('Helium thinks less in short tasks, the lesson analysis keeps its default', () async {
      const models = [GeminiModels.helium];
      await client(GeminiTask.short, models: models).sendMessage('Ahoj');
      await client(GeminiTask.long, models: models).sendMessage('Ahoj');
      await client(GeminiTask.short, models: [GeminiModels.flash3_8]).sendMessage('Ahoj');

      expect(api.bodies[0]['generationConfig'], {
        'thinkingConfig': {'thinkingLevel': 'medium'}
      });
      expect(api.bodies[1].containsKey('generationConfig'), isFalse);
      expect(api.bodies[2].containsKey('generationConfig'), isFalse);
    });
  });

  group('klienti podle úlohy', () {
    Future<ProviderContainer> container({String? key = 'test-key', String? savedModel}) async {
      SharedPreferences.setMockInitialValues({'gemini_model': ?savedModel});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        apiKeyProvider.overrideWith(() => FakeApiKeyNotifier(key)),
      ]);
      addTearDown(container.dispose);
      return container;
    }

    test('the model from settings goes first and the rest of the chain stays behind it', () async {
      final client = (await container(savedModel: GeminiModels.flashLite3_5)).read(geminiBatchClientProvider)!;

      expect(client.models.first, GeminiModels.flashLite3_5);
      expect(client.models, unorderedEquals(GeminiModels.quality));
      expect(client.task, GeminiTask.short);
    });

    test('the lesson analysis ignores the model from settings', () async {
      final client = (await container(savedModel: GeminiModels.flashLite3_5)).read(geminiAnalysisClientProvider)!;

      expect(client.models, GeminiModels.quality);
      expect(client.task, GeminiTask.long);
    });

    test('the drill starts on flash-lite whatever the settings say', () async {
      final client = (await container(savedModel: GeminiModels.flash3_8)).read(geminiDrillClientProvider)!;

      expect(client.models, GeminiModels.interactive);
      expect(client.models.first, GeminiModels.flashLite3_5);
      expect(client.task, GeminiTask.interactive);
    });

    test('background tasks run only on flash-lite and leave the 20 requests a day to the analysis', () async {
      // 24. 11. začal zápis starších lekcí na 3.6 Flash a na rozbor lekce 39 nezbyl limit
      final background = await container();
      for (final provider in [geminiBackgroundClientProvider, geminiDirectorClientProvider]) {
        expect(background.read(provider)!.models, [GeminiModels.flashLite3_5, GeminiModels.flashLite3_1]);
      }
    });

    test('without an API key there is no client', () async {
      for (final key in [null, '']) {
        final withoutKey = await container(key: key);
        for (final provider in [
          geminiBatchClientProvider,
          geminiDrillClientProvider,
          geminiAnalysisClientProvider,
          geminiDirectorClientProvider,
          geminiBackgroundClientProvider,
        ]) {
          expect(withoutKey.read(provider), isNull);
        }
      }
    });
  });
}
