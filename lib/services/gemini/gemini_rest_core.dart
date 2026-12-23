import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';

/// Druh chyby Gemini REST API – určuje, jak se služba zachová v kaskádě záložních modelů.
enum GeminiErrorKind {
  /// Neplatný nebo neoprávněný API klíč (401/403) – další modely nemá smysl zkoušet.
  auth,

  /// Model neexistuje nebo není pro klíč dostupný (404).
  notFound,

  /// Požadavek se na server nedostal (telefon je bez sítě) – další modely nemá smysl zkoušet.
  network,

  /// Dočasné přetížení, vyčerpaný limit nebo timeout (0/429/5xx) – model dostane cooldown.
  overloaded,

  /// Ostatní chyby (např. 400 Bad Request).
  other,
}

/// Roztřídí [DioException] z volání Gemini REST API.
GeminiErrorKind classifyGeminiError(DioException e) {
  if (e.type == DioExceptionType.connectionError || e.error is SocketException) {
    return GeminiErrorKind.network;
  }
  final statusCode = e.response?.statusCode ?? 0;
  if (statusCode == 401 || statusCode == 403) return GeminiErrorKind.auth;
  if (statusCode == 404) return GeminiErrorKind.notFound;
  // statusCode 0 = server neodpověděl (timeout nebo přerušené spojení)
  if (statusCode == 0 ||
      statusCode == 429 ||
      statusCode >= 500 ||
      e.type == DioExceptionType.connectionTimeout ||
      e.type == DioExceptionType.receiveTimeout) {
    return GeminiErrorKind.overloaded;
  }
  return GeminiErrorKind.other;
}

/// Zda chyba 429 hlásí vyčerpaný denní limit modelu (`quotaId` …PerDay…).
///
/// Bezplatná úroveň má u 3.8 a 3.6 Flash jen 20 požadavků denně, u flash-lite modelů 500.
/// Minutový limit vrací 429 taky, ale bez `PerDay`.
bool isDailyQuotaError(DioException e) {
  if (e.response?.statusCode != 429) return false;
  final data = e.response?.data;
  String text;
  try {
    text = data is String ? data : jsonEncode(data);
  } catch (_) {
    text = data.toString();
  }
  return text.contains('PerDay');
}

/// Vytáhne čitelnou chybovou zprávu z [DioException] (pole `error.message` v těle odpovědi).
String geminiErrorMessage(DioException e) {
  try {
    final data = e.response?.data;
    if (data is Map) {
      return data['error']?['message']?.toString() ?? e.message ?? e.toString();
    }
  } catch (_) {}
  return e.message ?? e.toString();
}

/// Odstraní z textové odpovědi modelu HTML/XML tagy (např. `</code>`) a markdown
/// (`**`, `*`, `` ` ``), které model občas přidá, a sjednotí mezery do jednoho řádku.
String stripModelFormatting(String raw) => raw
    .replaceAll(RegExp(r'<[^<>]*>'), '')
    .replaceAll(RegExp(r'[`*]'), '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// Společný HTTP klient pro Gemini REST endpoint `generateContent`.
class GeminiRestCore {
  static const String baseUrl =
      'https://generativelanguage.googleapis.com/v1beta/models';
  static const String decisionsUrl =
      'https://generativelanguage.googleapis.com/v1beta/decisions';

  final Dio _dio;

  /// [httpClientAdapter] nahrazuje síťovou vrstvu v testech.
  GeminiRestCore({
    required Duration connectTimeout,
    required Duration receiveTimeout,
    HttpClientAdapter? httpClientAdapter,
  }) : _dio = Dio(BaseOptions(
          connectTimeout: connectTimeout,
          receiveTimeout: receiveTimeout,
        )) {
    if (httpClientAdapter != null) _dio.httpClientAdapter = httpClientAdapter;
  }

  /// Zavolá `generateContent` modelu [model] a vrátí dekódované JSON tělo odpovědi.
  ///
  /// Chyby HTTP propadají jako [DioException] – roztřídí je [classifyGeminiError].
  Future<Map<String, dynamic>?> generateContent({
    required String apiKey,
    required String model,
    required Map<String, dynamic> body,
    Duration? sendTimeout,
    Duration? receiveTimeout,
  }) async {
    // Klíč jde v hlavičce, ne v adrese: adresu požadavku Dart vypisuje do textu výjimek
    // (HttpException „…, uri = …“) a ty končí v logu, který se stahuje z telefonu.
    final response = await _dio.post<Map<String, dynamic>>(
      '$baseUrl/$model:generateContent',
      data: body,
      options: Options(
        headers: {'Content-Type': 'application/json', 'x-goog-api-key': apiKey},
        sendTimeout: sendTimeout,
        receiveTimeout: receiveTimeout,
      ),
    );
    return response.data;
  }

  /// Zavolá Decisions API (`POST /v1beta/decisions`), model je v těle požadavku [body].
  /// Vrací pravděpodobnosti jednotlivých možností, žádný text.
  Future<Map<String, dynamic>?> createDecision({
    required String apiKey,
    required Map<String, dynamic> body,
    Duration? sendTimeout,
    Duration? receiveTimeout,
  }) async {
    final response = await _dio.post<Map<String, dynamic>>(
      decisionsUrl,
      data: body,
      options: Options(
        headers: {'Content-Type': 'application/json', 'x-goog-api-key': apiKey},
        sendTimeout: sendTimeout,
        receiveTimeout: receiveTimeout,
      ),
    );
    return response.data;
  }

  /// Části (`parts`) první kandidátní odpovědi, nebo null.
  static List<dynamic>? firstCandidateParts(Map<String, dynamic>? data) {
    final candidates = data?['candidates'] as List?;
    if (candidates == null || candidates.isEmpty) return null;
    return candidates[0]['content']?['parts'] as List?;
  }

  /// Text první části první kandidátní odpovědi, nebo null.
  static String? extractText(Map<String, dynamic>? data) {
    final parts = firstCandidateParts(data);
    if (parts == null || parts.isEmpty) return null;
    final text = parts[0]['text']?.toString();
    return (text == null || text.isEmpty) ? null : text;
  }

  /// Jako [extractText], ale místo null vyhodí výjimku s popisem, co v odpovědi chybí.
  static String requireText(Map<String, dynamic>? data) {
    if (data == null) throw Exception('Prázdná odpověď od serveru');
    final candidates = data['candidates'] as List?;
    if (candidates == null || candidates.isEmpty) {
      throw Exception('Žádní kandidáti v odpovědi: $data');
    }
    final content = candidates[0]['content'];
    final parts = content?['parts'] as List?;
    if (parts == null || parts.isEmpty) {
      throw Exception('Žádné části v odpovědi: $content');
    }
    final text = parts[0]['text']?.toString();
    if (text == null || text.isEmpty) throw Exception('Prázdný text v odpovědi');
    return text;
  }
}
