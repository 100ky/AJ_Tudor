import 'dart:async';
import 'package:dio/dio.dart';
import '../../core/gemini_models.dart';
import '../../core/utils/logger.dart';
import '../../data/models/chat_message.dart';
import 'gemini_rest_core.dart';
import 'model_waterfall.dart';

/// Požadavek se na server nedostal: telefon je bez sítě, nebo systém aplikaci
/// na pozadí odpojil (9. 11.: displej zhasl hned po hovoru a rozbor lekce selhal).
class GeminiNetworkException implements Exception {
  const GeminiNetworkException();

  @override
  String toString() => 'Exception: Chyba sítě (bez internetu). Zkontrolujte připojení.';
}

/// Žádný z modelů v řadě neodpověděl (přetížení, vyčerpaný limit, timeout). Je to dočasný
/// stav: úloha, která může počkat (rozbor lekce), se má zkusit později znovu.
class GeminiOverloadedException implements Exception {
  /// Poslední chyba, kterou server vrátil.
  final String lastError;

  const GeminiOverloadedException(this.lastError);

  @override
  String toString() => 'Exception: Všechny modely jsou momentálně přetížené. Poslední chyba: $lastError';
}

/// Druh úlohy: jak dlouho čekat na odpověď jednoho modelu a kterým modelem začít.
enum GeminiTask {
  /// Rozbor celé lekce a režisér hovoru: dlouhý vstup i výstup, běží na pozadí. Začíná se
  /// vždy prvním modelem řady.
  long(receiveTimeout: Duration(seconds: 45), startWithLastWorking: false),

  /// Krátká úloha: téma, chat, kartičky. Zaseknutý model se přeskočí dřív (příprava
  /// tématu 8. 11. čekala na 3.8 Flash 45 s, než 3.6 Flash téma připravil za 7 s) a začíná se
  /// modelem, který naposledy odpověděl.
  short(receiveTimeout: Duration(seconds: 20), startWithLastWorking: true),

  /// Úloha, při které student čeká na každou odpověď: dril. Ve zkoušce 30. 12. 2026 odpovídal
  /// flash-lite většinou do 3 s, nejdéle 10 s, a část dotazů se zasekla. Začíná se vždy prvním
  /// modelem řady: po výpadku flash-lite by jinak dril zůstal na modelu s 20 dotazy denně.
  interactive(receiveTimeout: Duration(seconds: 15), startWithLastWorking: false);

  const GeminiTask({required this.receiveTimeout, required this.startWithLastWorking});

  /// Jak dlouho čekat na odpověď jednoho modelu.
  final Duration receiveTimeout;

  /// Zda začít modelem, který naposledy odpověděl, místo prvního v řadě.
  final bool startWithLastWorking;
}

/// Klient pro jednorázové dotazy na Gemini (REST `generateContent`, bez streamování).
///
/// Modely [models] zkouší po řadě ([ModelWaterfall]): první je hlavní, další jsou záložní.
class GeminiBatchClient {
  /// API klíč pro přístup ke službám Google Gemini.
  final String apiKey;

  /// Řada modelů, viz řady podle úlohy v [GeminiModels].
  final List<String> models;

  final GeminiTask task;

  final GeminiRestCore _api;

  /// Cooldowny sdílí všichni klienti: model přetížený při přípravě tématu přeskočí i dril.
  static final ModelWaterfall _waterfall =
      ModelWaterfall('Gemini', overloadCooldown: const Duration(minutes: 3));

  /// O kolik déle než [GeminiTask.receiveTimeout] smí trvat celý dotaz i s připojením a odesláním.
  static const Duration _connectionAllowance = Duration(seconds: 10);

  /// [api] lze v testech nahradit vlastním REST jádrem.
  GeminiBatchClient(this.apiKey, {required this.models, required this.task, GeminiRestCore? api})
      : _api = api ??
            GeminiRestCore(
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: task.receiveTimeout,
            );

  /// Zapomene cooldowny modelů (pro testy).
  static void resetState() => _waterfall.reset();

  /// Pošle zprávu [text] a vrátí odpověď prvního modelu, který odpoví.
  ///
  /// [history] jsou předchozí zprávy konverzace od nejstarší, uživatel a model se v nich
  /// střídají. Server si mezi dotazy nic nepamatuje: o čem historie mlčí, to model neví.
  /// [responseSchema] je volitelné schéma pro vynucení strukturovaného JSON výstupu,
  /// [systemPrompt] systémová instrukce. Když neodpoví žádný model, vyhodí
  /// [GeminiOverloadedException], bez sítě [GeminiNetworkException].
  ///
  /// Teplota se neposílá: modely Gemini 3.6+ a 4 ji ignorují a u starších Gemini 3
  /// dokumentace radí nechat výchozí hodnotu, jinak se zhoršuje uvažování.
  Future<String> sendMessage(
    String text, {
    List<ChatMessage> history = const [],
    Map<String, dynamic>? responseSchema,
    String? systemPrompt,
  }) async {
    final contents = [
      for (final message in [...history, ChatMessage(text, isUser: true)])
        {
          'role': message.isUser ? 'user' : 'model',
          'parts': [
            {'text': message.text}
          ]
        }
    ];
    final result = await _waterfall.run(
      models,
      (model) {
        L.i('Zkouším model: $model...');
        return _callApi(
          model: model,
          contents: contents,
          responseSchema: responseSchema,
          systemPrompt: systemPrompt,
        );
      },
      startWithLastWorking: task.startWithLastWorking,
      // Chybu 400 nebo prázdnou odpověď jiný model nevyřeší, má se o ní dozvědět volající
      rethrowOtherErrors: true,
    );

    switch (result) {
      case ModelAnswer(:final value, :final model):
        if (model != models.first) L.w('⚠️ Fallback úspěšný s modelem: $model');
        return value;
      case NoModelAnswer(reason: NoAnswerReason.rejectedKey):
        return '🔑 Neplatný API klíč. Zkontroluj ho v Nastavení.';
      case NoModelAnswer(reason: NoAnswerReason.offline):
        throw const GeminiNetworkException();
      case NoModelAnswer(:final lastError):
        // Výjimka, ne text: ten by rozbil čtení JSON a agenti by nepoznali, že to mají zkusit později
        throw GeminiOverloadedException(lastError);
    }
  }

  /// Zavolá `generateContent` jednoho modelu a vrátí text odpovědi.
  Future<String> _callApi({
    required String model,
    required List<Map<String, dynamic>> contents,
    Map<String, dynamic>? responseSchema,
    String? systemPrompt,
  }) async {
    final thinkingLevel = task == GeminiTask.long ? null : GeminiModels.shortTaskThinkingLevel[model];
    final generationConfig = <String, dynamic>{
      if (responseSchema != null) ...{
        'responseMimeType': 'application/json',
        'responseSchema': responseSchema,
      },
      if (thinkingLevel != null) 'thinkingConfig': {'thinkingLevel': thinkingLevel},
    };

    final body = <String, dynamic>{
      if (systemPrompt != null && systemPrompt.isNotEmpty)
        'system_instruction': {
          'parts': [
            {'text': systemPrompt}
          ]
        },
      'contents': contents,
      if (generationConfig.isNotEmpty) 'generationConfig': generationConfig,
    };

    final limit = task.receiveTimeout + _connectionAllowance;
    final data = await _api
        .generateContent(
          apiKey: apiKey,
          model: model,
          body: body,
          sendTimeout: const Duration(seconds: 15),
          receiveTimeout: task.receiveTimeout,
        )
        .timeout(
          limit,
          // Stejná chyba jako timeout z Dia, aby se zkusil další model. TimeoutException
          // dřív platila za neočekávanou chybu a rozbor lekce na ní skončil.
          onTimeout: () => throw DioException.receiveTimeout(
            timeout: limit,
            requestOptions: RequestOptions(path: model),
          ),
        );

    return GeminiRestCore.requireText(data);
  }
}
