import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:aj_tudor/services/gemini/gemini_json.dart';
import 'package:aj_tudor/services/gemini/gemini_rest_core.dart';
import '../../helpers/fake_gemini.dart';

/// Síťová vrstva, která nic neposílá: zapamatuje si požadavky a vrátí [body] jako JSON.
class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter(this.body);

  final String body;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return ResponseBody.fromString(body, 200, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  group('classifyGeminiError', () {
    test('401 and 403 are auth errors', () {
      expect(classifyGeminiError(httpError(401)), GeminiErrorKind.auth);
      expect(classifyGeminiError(httpError(403)), GeminiErrorKind.auth);
    });

    test('404 means the model was not found', () {
      expect(classifyGeminiError(httpError(404)), GeminiErrorKind.notFound);
    });

    test('429, every 5xx and a timeout are overload', () {
      for (final code in [429, 500, 502, 503, 504]) {
        expect(classifyGeminiError(httpError(code)), GeminiErrorKind.overloaded, reason: 'status $code');
      }
      for (final type in [
        DioExceptionType.connectionTimeout,
        DioExceptionType.sendTimeout,
        DioExceptionType.receiveTimeout,
      ]) {
        expect(classifyGeminiError(noResponseError(type)), GeminiErrorKind.overloaded, reason: '$type');
      }
    });

    test('a request that did not leave the phone is a network error', () {
      expect(classifyGeminiError(noResponseError(DioExceptionType.connectionError)), GeminiErrorKind.network);
      // Přerušené spojení Dio někdy hlásí jako neznámou chybu
      final socket = DioException(
        requestOptions: RequestOptions(),
        error: const SocketException('Software caused connection abort'),
      );
      expect(classifyGeminiError(socket), GeminiErrorKind.network);
    });

    test('400 is another error', () {
      expect(classifyGeminiError(httpError(400)), GeminiErrorKind.other);
    });
  });

  test('isDailyQuotaError tells the daily limit from the minute one and from overload', () {
    expect(isDailyQuotaError(quotaError(daily: true)), isTrue);
    expect(isDailyQuotaError(quotaError(daily: false)), isFalse);
    expect(isDailyQuotaError(httpError(503)), isFalse);
  });

  group('geminiErrorMessage', () {
    test('prefers error.message from the response body', () {
      final e = httpError(400, data: {
        'error': {'message': 'API key not valid'}
      });
      expect(geminiErrorMessage(e), 'API key not valid');
    });

    test('falls back to the Dio message', () {
      expect(geminiErrorMessage(httpError(500, data: 'oops')), 'dio message');
    });
  });

  group('GeminiRestCore response parsing', () {
    test('extractText returns the first text part', () {
      expect(GeminiRestCore.extractText(textResponse('Ahoj')), 'Ahoj');
    });

    test('extractText returns null for empty or malformed responses', () {
      expect(GeminiRestCore.extractText(null), isNull);
      expect(GeminiRestCore.extractText({'candidates': []}), isNull);
      expect(GeminiRestCore.extractText(textResponse('')), isNull);
      expect(
        GeminiRestCore.extractText({
          'candidates': [
            {'content': {'parts': []}}
          ]
        }),
        isNull,
      );
    });

    test('requireText explains what is missing', () {
      expect(GeminiRestCore.requireText(textResponse('OK')), 'OK');
      expect(
        () => GeminiRestCore.requireText(null),
        throwsA(isA<Exception>().having((e) => '$e', 'message', contains('Prázdná odpověď'))),
      );
      expect(
        () => GeminiRestCore.requireText({'candidates': []}),
        throwsA(isA<Exception>().having((e) => '$e', 'message', contains('Žádní kandidáti'))),
      );
      expect(
        () => GeminiRestCore.requireText(textResponse('')),
        throwsA(isA<Exception>().having((e) => '$e', 'message', contains('Prázdný text'))),
      );
    });

    test('firstCandidateParts exposes non-text parts (e.g. TTS audio)', () {
      final parts = GeminiRestCore.firstCandidateParts({
        'candidates': [
          {
            'content': {
              'parts': [
                {
                  'inlineData': {'mimeType': 'audio/pcm', 'data': 'AAAA'}
                }
              ]
            }
          }
        ]
      });
      expect(parts, hasLength(1));
      expect(parts!.first['inlineData']['data'], 'AAAA');
    });
  });

  group('GeminiRestCore request', () {
    test('the API key travels in a header, never in the URL', () async {
      final adapter = _RecordingAdapter('{"candidates": []}');
      final api = GeminiRestCore(
        connectTimeout: const Duration(seconds: 1),
        receiveTimeout: const Duration(seconds: 1),
        httpClientAdapter: adapter,
      );

      await api.generateContent(apiKey: 'secret-key', model: 'gemini-test', body: const {'contents': []});

      final request = adapter.requests.single;
      // Adresu Dart vypisuje do textu výjimek, a ty končí v logu
      expect(request.uri.toString(), '${GeminiRestCore.baseUrl}/gemini-test:generateContent');
      expect(request.uri.toString(), isNot(contains('secret-key')));
      expect(request.headers['x-goog-api-key'], 'secret-key');
    });
  });

  group('decodeModelJson', () {
    test('decodes plain JSON', () {
      expect(decodeModelJson('{"a": 1}'), {'a': 1});
    });

    test('strips ```json fences', () {
      expect(decodeModelJson('```json\n{"target": "give up"}\n```'), {'target': 'give up'});
    });

    test('strips bare ``` fences around a list', () {
      expect(decodeModelJson('```\n[1, 2]\n```'), [1, 2]);
    });

    test('stripCodeFences trims whitespace around the fenced content', () {
      expect(stripCodeFences('```json\n  {}  \n```\n\n'), '{}');
    });

    test('invalid JSON still throws FormatException', () {
      expect(() => decodeModelJson('not json'), throwsFormatException);
    });
  });
}
