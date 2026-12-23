import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/constants/gemini_models.dart';
import '../../core/utils/logger.dart';
import '../../core/config/config_providers.dart';
import '../audio/pcm_wav.dart' as wav;
import '../prompt/task_prompts.dart';
import 'gemini_json.dart';
import 'gemini_rest_core.dart';
import 'model_waterfall.dart';

/// Výsledek vyhodnocení výslovnosti konkrétního slova.
class WordPronunciationResult {
  final String expectedWord;
  final String recognizedWord;
  final bool isAccurate;
  final double confidence;
  final String? phoneticTip;

  const WordPronunciationResult({
    required this.expectedWord,
    required this.recognizedWord,
    required this.isAccurate,
    this.confidence = 1.0,
    this.phoneticTip,
  });
}

/// Celkový výsledek analýzy výslovnosti nahrávky studenta.
class PronunciationAnalysis {
  final String referenceText;
  final String transcribedText;
  final double overallScore; // 0.0 až 1.0
  final List<WordPronunciationResult> words;
  final String feedback;

  const PronunciationAnalysis({
    required this.referenceText,
    required this.transcribedText,
    required this.overallScore,
    required this.words,
    required this.feedback,
  });
}

/// Služba pro vyhodnocování výslovnosti modely Gemini s audio vstupem.
class PronunciationService {
  final Ref _ref;
  final GeminiRestCore _api;

  static final ModelWaterfall _waterfall =
      ModelWaterfall('Výslovnost', overloadCooldown: const Duration(minutes: 3));

  /// [api] lze v testech nahradit vlastním REST jádrem.
  PronunciationService(this._ref, {GeminiRestCore? api})
      : _api = api ??
            GeminiRestCore(
              connectTimeout: const Duration(seconds: 4),
              receiveTimeout: const Duration(seconds: 8),
            );

  /// Zapomene cooldowny a naposledy funkční model (pro testy).
  static void resetState() => _waterfall.reset();

  /// Převede surová PCM 16-bit Mono data na standardní WAV soubor s 44-bytovou hlavičkou.
  Uint8List pcm16ToWav(List<int> pcmBytes, {int sampleRate = 16000, int channels = 1}) =>
      wav.pcm16ToWav(pcmBytes, sampleRate: sampleRate, channels: channels);

  /// Vyhodnotí mluvenou odpověď studenta pro zadanou kartičku.
  Future<PronunciationAnalysis?> evaluateSpokenAnswer({
    required List<int> audioBytes,
    required String expectedEnglish,
    String? promptContext,
  }) async {
    return evaluatePronunciation(
      audioBytes: audioBytes,
      referenceText: expectedEnglish,
      instructionHint: promptContext != null
          ? TaskPrompts.spokenAnswerHint(
              promptContext: promptContext,
              expectedEnglish: expectedEnglish,
            )
          : null,
    );
  }

  /// Analyzuje nahrávku studenta a porovná ji se vzorovou větou.
  /// 
  /// [audioBytes] jsou audio byty (16kHz PCM nebo WAV).
  /// [referenceText] je vzorový text, který měl student říct.
  Future<PronunciationAnalysis?> evaluatePronunciation({
    required List<int> audioBytes,
    required String referenceText,
    String? instructionHint,
    String mimeType = 'audio/wav',
  }) async {
    final apiKey = _ref.read(apiKeyProvider);
    if (apiKey == null || apiKey.isEmpty) {
      L.w('PronunciationService: Chybí API klíč.');
      return null;
    }

    try {
      // Pokud data nemají RIFF hlavičku, automaticky je zabalíme do WAV
      List<int> effectiveBytes = audioBytes;
      if (audioBytes.length > 4 &&
          !(audioBytes[0] == 0x52 &&
              audioBytes[1] == 0x49 &&
              audioBytes[2] == 0x46 &&
              audioBytes[3] == 0x46)) {
        effectiveBytes = pcm16ToWav(audioBytes, sampleRate: 16000, channels: 1);
      }

      final base64Audio = base64Encode(effectiveBytes);

      final systemPrompt = TaskPrompts.pronunciationSystem(
        referenceText: referenceText,
        instructionHint: instructionHint,
      );

      final requestBody = {
        'contents': [
          {
            'parts': [
              {
                'inlineData': {
                  'mimeType': mimeType,
                  'data': base64Audio,
                }
              },
              {'text': TaskPrompts.pronunciationRequest(referenceText)}
            ]
          }
        ],
        'systemInstruction': {
          'parts': [
            {'text': systemPrompt}
          ]
        },
        'generationConfig': {
          'responseMimeType': 'application/json',
        }
      };

      final result = await _waterfall.run(
        GeminiModels.interactive,
        (model) async {
          final data = await _api.generateContent(apiKey: apiKey, model: model, body: requestBody);
          final text = GeminiRestCore.extractText(data);
          return text == null ? null : _parseAnalysis(decodeModelJson(text), referenceText);
        },
        startWithLastWorking: true,
      );

      switch (result) {
        case ModelAnswer(:final value, :final model):
          L.i('PronunciationService: Výslovnost úspěšně analyzována modelem $model.');
          return value;
        case NoModelAnswer():
          return null;
      }
    } catch (e, stack) {
      L.e('Chyba při vyhodnocování výslovnosti', e, stack);
      return null;
    }
  }

  /// Převede odpověď modelu na [PronunciationAnalysis].
  static PronunciationAnalysis _parseAnalysis(dynamic json, String referenceText) {
    final words = json['words'];
    // Bez přepisu nebo skóre nejde o správnou odpověď (dřív chybějící skóre znamenalo 0,8)
    final transcribed = json['transcribedText']?.toString().trim() ?? '';
    final score = transcribed.isEmpty ? 0.0 : (double.tryParse(json['overallScore']?.toString() ?? '') ?? 0.0);
    return PronunciationAnalysis(
      referenceText: referenceText,
      transcribedText: transcribed,
      overallScore: score.clamp(0.0, 1.0),
      words: [
        if (words is List)
          for (final word in words)
            if (word is Map)
              WordPronunciationResult(
                expectedWord: word['expectedWord']?.toString() ?? '',
                recognizedWord: word['recognizedWord']?.toString() ?? '',
                isAccurate: word['isAccurate'] == true,
                confidence: double.tryParse(word['confidence']?.toString() ?? '1.0') ?? 1.0,
                phoneticTip: word['phoneticTip']?.toString(),
              ),
      ],
      feedback: json['feedback']?.toString() ?? (transcribed.isEmpty ? 'V nahrávce není slyšet řeč.' : ''),
    );
  }
}

/// Globální Riverpod provider pro [PronunciationService].
final pronunciationServiceProvider = Provider<PronunciationService>((ref) {
  return PronunciationService(ref);
});

