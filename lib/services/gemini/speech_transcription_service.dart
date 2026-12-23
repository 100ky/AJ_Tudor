import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/config/config_providers.dart';
import '../../core/constants/gemini_models.dart';
import '../../core/utils/logger.dart';
import '../audio/pcm_wav.dart';
import '../prompt/task_prompts.dart';
import 'gemini_rest_core.dart';
import 'model_waterfall.dart';

/// Opravný přepis repliky studenta z jejího nahraného zvuku.
///
/// Živý přepis Gemini Live občas zapíše češtinu nebo angličtinu jiným jazykem
/// („¿Qué?“, „Jeden Tag nach der Schule“) a konverzačnímu modelu se jazyk přepisu
/// nastavit nedá. Stejný zvuk se proto po replice přepíše znovu běžným modelem
/// s pokynem, že student mluví česky nebo anglicky.
class SpeechTranscriptionService {
  final Ref _ref;
  final GeminiRestCore _api;

  static final ModelWaterfall _waterfall =
      ModelWaterfall('Opravný přepis', overloadCooldown: const Duration(minutes: 2));

  static final RegExp _silence = RegExp(r'^\(ticho\)\.?$', caseSensitive: false);

  // Model občas napíše značku ticha a pak i řeč („(ticho) Nevím…“, lekce 25)
  static final RegExp _silencePrefix = RegExp(r'^\(ticho\)\.?\s+(?=\S)', caseSensitive: false);

  /// Kolik sekund zvuku je „dlouhá“ nahrávka, ze které přepis na dvě slova nestačí.
  /// Nahrávka obsahuje i 2 s ticha na konci a úvod před řečí, takže zopakované „their
  /// parents“ mívá 4 s (9. 11.: zbytečně se kvůli tomu ptal další model).
  static const int longAudioSeconds = 7;

  /// Přepis na nejvýš dvě slova z nahrávky delší než [longAudioSeconds] je podezřelý:
  /// flash-lite v lekci 25 přepsal 13 s řeči („I work with AI. The AI explain me…“) jako „Hm,“.
  /// Pak se zkusí další model a krátký přepis platí, jen když ho nikdo nepřekoná.
  static bool isSuspiciouslyShort(String transcript, int pcmBytes) {
    return wordCount(transcript) <= 2 && pcmBytes >= longAudioSeconds * 32000;
  }

  /// Počet slov přepisu (bez samotné interpunkce).
  static int wordCount(String transcript) =>
      transcript.split(RegExp(r'\s+')).where((w) => RegExp(r'\w', unicode: true).hasMatch(w)).length;

  /// Zda se přepis krátké repliky vejde do [voicedMs] hlasu: tři slova a další slovo
  /// na každých 150 ms. 9. 11. mikrofon zachytil 240 ms hlasu ženy, která vedle telefonovala,
  /// a model z toho podle otázky tutora vymyslel větu o devíti slovech.
  static bool fitsVoicedTime(String transcript, int voicedMs) => wordCount(transcript) <= 3 + voicedMs ~/ 150;

  /// Jak dlouho čekat na odpověď jednoho modelu. Přepis repliky běžně trvá 1–5 s a celý
  /// opravný přepis má 20 s, takže se při zaseknutém modelu stihne zkusit další
  /// (lekce 22: flash-lite neodpovídal 20 s a uložil se jen neúplný živý přepis).
  static const Duration modelTimeout = Duration(seconds: 9);

  /// [api] lze v testech nahradit vlastním REST jádrem.
  SpeechTranscriptionService(this._ref, {GeminiRestCore? api})
      : _api = api ??
            GeminiRestCore(
              connectTimeout: const Duration(seconds: 5),
              receiveTimeout: modelTimeout,
            );

  /// Resetuje cooldowny modelů (pro testy).
  static void resetState() => _waterfall.reset();

  /// Přepíše zvuk [pcm16] (PCM 16-bit, 16 kHz, mono).
  ///
  /// Vrátí prázdný text, když v nahrávce žádná řeč není, a null, když se přepis
  /// nepodařil – pak platí živý přepis z Gemini Live.
  Future<String?> transcribe(List<int> pcm16, {String? previousTutorLine}) async {
    if (pcm16.isEmpty) return null;
    final apiKey = _ref.read(apiKeyProvider);
    if (apiKey == null || apiKey.isEmpty) return null;

    final body = <String, dynamic>{
      'systemInstruction': {
        'parts': [
          {'text': TaskPrompts.speechTranscriptionSystem}
        ]
      },
      'contents': [
        {
          'role': 'user',
          'parts': [
            {
              'inlineData': {
                'mimeType': 'audio/wav',
                'data': base64Encode(pcm16ToWav(pcm16)),
              }
            },
            {'text': TaskPrompts.speechTranscriptionRequest(previousTutorLine: previousTutorLine)},
          ]
        }
      ],
    };

    // Podezřele krátký přepis platí, jen když ho nepřekoná žádný další model
    String? shortResult;
    final result = await _waterfall.run<({String? text})>(
      GeminiModels.transcription,
      (model) async {
        final data = await _api.generateContent(apiKey: apiKey, model: model, body: body);
        final raw = GeminiRestCore.extractText(data);
        if (raw == null) return null;

        final clean = stripModelFormatting(raw).replaceFirst(_silencePrefix, '');
        if (TaskPrompts.isTranscriptionPromptEcho(clean)) {
          L.w('Opravný přepis: model $model vrátil místo přepisu své zadání, výsledek zahazuji.');
          return (text: null);
        }
        final text = _silence.hasMatch(clean) ? '' : clean;
        if (text.isNotEmpty && isSuspiciouslyShort(text, pcm16.length)) {
          L.w('Opravný přepis: model $model vrátil z ${pcm16.length ~/ 32000} s zvuku jen „$text“, zkouším další.');
          shortResult ??= text;
          return null;
        }
        return (text: text);
      },
      startWithLastWorking: true,
    );

    return switch (result) {
      ModelAnswer(:final value) => value.text,
      NoModelAnswer(reason: NoAnswerReason.offline) => null,
      NoModelAnswer() => shortResult,
    };
  }
}

/// Poskytuje [SpeechTranscriptionService].
final speechTranscriptionServiceProvider =
    Provider<SpeechTranscriptionService>((ref) => SpeechTranscriptionService(ref));
