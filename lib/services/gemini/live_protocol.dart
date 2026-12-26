/// Formát zpráv Gemini Live API: co aplikace posílá a co odpovídá server.
///
/// Jen čisté funkce bez spojení a bez Flutteru, aby se stejným nastavením hovoru mohl
/// pracovat i nástroj `tool/prompt_eval`. Spojení řídí `GeminiLiveClient` (hovor)
/// a `LiveCaptionClient` (průběžný přepis řeči studenta).
library;

import 'dart:convert';
import 'dart:typed_data';

/// Adresa spojení s Live API. Klíč v ní být musí, jinde v adresách požadavků nesmí
/// (hlídá `test/architecture_test.dart`).
Uri liveSocketUri(String apiKey) => Uri.parse(
    'wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent?key=$apiKey');

// ── Odchozí zprávy ──────────────────────────────────────────────────────────

/// Úvodní nastavení hovoru: model, hlas, instrukce tutora a přepis řeči obou stran.
///
/// [extraFields] se přidají přímo do `setup` (souvislý hovor: `sessionResumption`
/// a `contextWindowCompression`). Nástroje (`tools`) se neposílají, kvůli nim zamrzal zvuk.
Map<String, dynamic> liveSetupMessage({
  required String modelName,
  required String systemPrompt,
  required String voiceName,
  Map<String, dynamic> extraFields = const {},
}) =>
    {
      'setup': {
        'model': modelName.startsWith('models/') ? modelName : 'models/$modelName',
        'generationConfig': {
          'responseModalities': ['AUDIO'],
          'speechConfig': {
            'voiceConfig': {
              'prebuiltVoiceConfig': {'voiceName': voiceName}
            }
          },
        },
        'systemInstruction': {
          'parts': [
            {'text': systemPrompt}
          ]
        },
        'inputAudioTranscription': <String, dynamic>{},
        'outputAudioTranscription': <String, dynamic>{},
        // Začátek a konec řeči studenta ohlašuje aplikace podle místní detekce řeči
        // (activityStart / activityEnd). Serverová detekce s nízkou citlivostí na konec
        // řeči nechávala studenta čekat, po audioStreamEnd řeč někdy neuzavřela vůbec
        // a přes pauzu slévala repliky dohromady.
        'realtimeInputConfig': {
          'automaticActivityDetection': {'disabled': true},
          'activityHandling': 'START_OF_ACTIVITY_INTERRUPTS',
          'turnCoverage': 'TURN_INCLUDES_ONLY_ACTIVITY',
        },
        ...extraFields,
      }
    };

/// Úvodní nastavení průběžného přepisu řeči studenta. Model jen přepisuje a neodpovídá.
///
/// [languageCodes] jsou jazyky, které má v řeči čekat (student je v jedné větě míchá).
/// Začátek a konec řeči ohlašuje aplikace, stejně jako u hovoru.
Map<String, dynamic> liveCaptionSetupMessage({
  required String modelName,
  required List<String> languageCodes,
}) =>
    {
      'setup': {
        'model': 'models/$modelName',
        'generationConfig': {
          'responseModalities': ['TEXT'],
        },
        'realtimeInputConfig': {
          'automaticActivityDetection': {'disabled': true},
        },
        'inputAudioTranscription': {'languageCodes': languageCodes},
      }
    };

/// Kus zvuku studenta (PCM 16 bit, 16 kHz).
Map<String, dynamic> liveAudioMessage(List<int> pcm16) => {
      'realtimeInput': {
        'audio': {'mimeType': 'audio/pcm;rate=16000', 'data': base64Encode(pcm16)}
      }
    };

/// Text do hovoru. S [turnComplete] na něj model hned odpoví, jinak si ho jen přidá
/// do kontextu a čeká na další řeč studenta.
Map<String, dynamic> liveTextMessage({
  required String role,
  required String text,
  required bool turnComplete,
}) =>
    {
      'clientContent': {
        'turns': [
          {
            'role': role,
            'parts': [
              {'text': text}
            ]
          }
        ],
        'turnComplete': turnComplete,
      }
    };

// ── Příchozí zprávy ─────────────────────────────────────────────────────────

/// Jedna událost ze zprávy serveru. Jedna zpráva jich může nést víc.
sealed class LiveServerEvent {}

/// Události bez dalších údajů.
enum LiveSignal implements LiveServerEvent {
  /// Server potvrdil nastavení, spojení přijímá zprávy.
  setupComplete,

  /// Student skočil tutorovi do řeči.
  interrupted,

  /// Tutor odpověď dokončil.
  turnComplete,

  /// Model má odpověď vygenerovanou, její zvuk ale ještě může hrát.
  generationComplete,

  /// Server spojení brzy zavře.
  goAway,
}

/// Server potvrdil začátek nebo konec řeči studenta.
final class LiveVoiceActivity implements LiveServerEvent {
  final Object data;

  LiveVoiceActivity(this.data);
}

/// Server ohlásil chybu. Zbytek zprávy se už nečte.
final class LiveServerError implements LiveServerEvent {
  final String message;

  LiveServerError(this.message);
}

/// Kolik tokenů server započítal za tah. Velikost kontextu z toho poznat nejde: v lekci 45
/// hlásil po první replice 8 tisíc, o pět dní později se skoro stejným promptem 20 tisíc
/// a za delší repliku studenta až 100 tisíc.
final class LiveTokenUsage implements LiveServerEvent {
  final int total;

  /// Celý záznam `usageMetadata` s rozpisem (vstup, odpověď, přemýšlení…).
  final Map<dynamic, dynamic> details;

  LiveTokenUsage(this.total, this.details);
}

/// Kousek živého přepisu řeči studenta.
final class LiveStudentTranscript implements LiveServerEvent {
  final String text;

  LiveStudentTranscript(this.text);
}

/// Dosavadní odhad toho, co student právě říká. Každý další nahrazuje předchozí, konečné
/// znění přijde jako [LiveStudentTranscript]. Posílá ho jen model pro průběžný přepis.
final class LiveStudentInterim implements LiveServerEvent {
  final String text;

  LiveStudentInterim(this.text);
}

/// Kousek přepisu řeči tutora.
final class LiveTutorTranscript implements LiveServerEvent {
  final String text;

  LiveTutorTranscript(this.text);
}

/// Kousek odpovědi, který tutor poslal rovnou jako text.
final class LiveTutorText implements LiveServerEvent {
  final String text;

  LiveTutorText(this.text);
}

/// Kousek řeči tutora (PCM 16 bit, 24 kHz).
final class LiveTutorAudio implements LiveServerEvent {
  final Uint8List pcm;

  LiveTutorAudio(this.pcm);
}

/// Token pro navázání na hovor (zpráva `sessionResumptionUpdate`).
final class LiveSessionResumption implements LiveServerEvent {
  final Map<dynamic, dynamic> data;

  LiveSessionResumption(this.data);
}

/// Rozebere zprávu serveru na události v pořadí, v jakém je má hovor zpracovat.
///
/// Spotřeba tokenů jde před koncem tahu ze stejné zprávy: agent podle ní při konci tahu
/// rozhoduje, jestli spojení obnovit. `goAway` je poslední, aby se nejdřív zpracoval zbytek.
///
/// Události vznikají postupně (`sync*`), takže poškozená část zprávy vyhodí výjimku až ve
/// chvíli, kdy jsou všechny události před ní zpracované. Názvy polí server posílá
/// v camelCase, přijímají se i ve snake_case.
Iterable<LiveServerEvent> parseLiveServerMessage(Map<dynamic, dynamic> message) sync* {
  final voiceActivity = message['voiceActivity'] ?? message['voice_activity'];
  if (voiceActivity != null) yield LiveVoiceActivity(voiceActivity);

  if (message.containsKey('setupComplete') || message.containsKey('setup_complete')) {
    yield LiveSignal.setupComplete;
  }

  if (message.containsKey('error')) {
    final error = message['error'];
    final text = error is Map ? error['message'] : error;
    yield LiveServerError('${text ?? 'Neznámá chyba serveru'}');
    return;
  }

  final usage = message['usageMetadata'] ?? message['usage_metadata'];
  if (usage is Map) {
    final total = int.tryParse('${usage['totalTokenCount'] ?? usage['total_token_count']}') ?? 0;
    if (total > 0) yield LiveTokenUsage(total, usage);
  }

  final content = message['serverContent'] ?? message['server_content'];
  if (content is Map) yield* _parseServerContent(content);

  final resumption = message['sessionResumptionUpdate'] ?? message['session_resumption_update'];
  if (resumption is Map) yield LiveSessionResumption(resumption);

  if (message.containsKey('goAway') || message.containsKey('go_away')) yield LiveSignal.goAway;
}

Iterable<LiveServerEvent> _parseServerContent(Map<dynamic, dynamic> content) sync* {
  if (content['interrupted'] == true) yield LiveSignal.interrupted;

  final interim = (content['interimInputTranscription'] ?? content['interim_input_transcription'])?['text'];
  if (interim is String) yield LiveStudentInterim(interim);

  final studentText = (content['inputTranscription'] ?? content['input_transcription'])?['text'];
  if (studentText is String) yield LiveStudentTranscript(studentText);

  final tutorText = (content['outputTranscription'] ?? content['output_transcription'])?['text'];
  if (tutorText is String) yield LiveTutorTranscript(tutorText);

  final parts = (content['modelTurn'] ?? content['model_turn'])?['parts'];
  if (parts is List) {
    for (final part in parts) {
      // Úvahy modelu do odpovědi nepatří
      if (part['thought'] == true) continue;

      final inlineData = part['inlineData'] ?? part['inline_data'];
      final text = part['text'];
      if (inlineData != null) {
        final mimeType = '${inlineData['mimeType'] ?? inlineData['mime_type']}';
        if (mimeType.startsWith('audio/pcm')) yield LiveTutorAudio(base64Decode(inlineData['data'] as String));
      } else if (text is String) {
        yield LiveTutorText(text);
      }
    }
  }

  if ((content['turnComplete'] ?? content['turn_complete']) == true) yield LiveSignal.turnComplete;
  if (content.containsKey('generationComplete')) yield LiveSignal.generationComplete;
}
