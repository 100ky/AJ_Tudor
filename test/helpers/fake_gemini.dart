import 'package:aj_tudor/core/config/config_providers.dart';
import 'package:aj_tudor/services/gemini/gemini_rest_core.dart';
import 'package:dio/dio.dart';
import 'package:mocktail/mocktail.dart';

/// REST jádro pro testy služeb: na síť nic neposílá, odpovědi určí test přes `when`.
class MockRestCore extends Mock implements GeminiRestCore {}

/// API klíč místo zabezpečeného úložiště telefonu.
class FakeApiKeyNotifier extends ApiKeyNotifier {
  final String? key;

  FakeApiKeyNotifier([this.key = 'test-key']);

  @override
  String? build() => key;
}

/// Odpověď `generateContent` s textem [text].
Map<String, dynamic> textResponse(String text) => {
      'candidates': [
        {
          'content': {
            'parts': [
              {'text': text}
            ]
          }
        }
      ]
    };

/// Chyba, se kterou server odpověděl: stav [statusCode] a tělo [data].
DioException httpError(int statusCode, {Object? data}) {
  final options = RequestOptions(path: '/models/test:generateContent');
  return DioException(
    requestOptions: options,
    type: DioExceptionType.badResponse,
    message: 'dio message',
    response: Response(requestOptions: options, statusCode: statusCode, data: data),
  );
}

/// Chyba, při které server neodpověděl: timeout nebo výpadek sítě.
DioException noResponseError(DioExceptionType type) => DioException(
      requestOptions: RequestOptions(path: '/models/test:generateContent'),
      type: type,
      message: 'dio message',
    );

/// Vyčerpaná kvóta (429). Denní limit se od minutového pozná podle `quotaId`.
DioException quotaError({required bool daily}) => httpError(429, data: {
      'error': {
        'code': 429,
        'message': 'You exceeded your current quota, please check your plan and billing details.',
        'status': 'RESOURCE_EXHAUSTED',
        'details': [
          {
            '@type': 'type.googleapis.com/google.rpc.QuotaFailure',
            'violations': [
              {'quotaId': 'GenerateRequestsPer${daily ? 'Day' : 'Minute'}PerProjectPerModel-FreeTier'}
            ],
          }
        ],
      }
    });
