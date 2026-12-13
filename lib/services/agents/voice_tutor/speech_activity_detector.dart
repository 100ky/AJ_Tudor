import 'dart:math' as math;
import 'dart:typed_data';

import 'background_sound_gate.dart';

/// Hlasitost bloku PCM 16-bit little-endian, normalizovaná do 0.0–1.0.
///
/// Používá odmocninu z RMS, aby byla citlivější na tichou řeč.
double pcm16Volume(List<int> buffer) {
  if (buffer.length < 2) return 0.0;

  double sum = 0;
  final int sampleCount = buffer.length ~/ 2;
  final byteData = ByteData.sublistView(Uint8List.fromList(buffer));

  for (int i = 0; i < buffer.length - 1; i += 2) {
    final int sample = byteData.getInt16(i, Endian.little);
    sum += sample * sample;
  }

  final double rms = math.sqrt(sum / sampleCount);
  return math.sqrt(rms / 32768.0);
}

/// Úroveň zvuku vůči prahům detektoru řeči.
enum VoiceLevel {
  /// Zřetelná řeč (nad startovním prahem).
  speech,

  /// Ticho (pod prahem pro udržení řeči).
  silence,

  /// Doznívání řeči mezi oběma prahy.
  sustain,
}

/// Lokální detekce hlasové aktivity (VAD) s adaptivním prahem šumu a zvuku v pozadí
/// ([BackgroundSoundGate]).
///
/// Prahy tvoří Schmittův klopný obvod (hysterezi): pro zahájení řeči je potřeba
/// vyšší hlasitost než pro její udržení, takže měkké souhlásky a doznívání
/// nepřerušují detekovanou řeč.
class SpeechActivityDetector {
  static const double initialNoiseFloor = 0.050;

  /// Nejnižší hlasitost nutná pro udržení již detekované řeči.
  static const double _minHoldThreshold = 0.058;

  final BackgroundSoundGate _background = BackgroundSoundGate(audibleLevel: _minHoldThreshold);
  double _noiseFloor = initialNoiseFloor;
  int _voicedMs = 0;

  /// Aktuální odhad okolního šumu.
  double get noiseFloor => _noiseFloor;

  /// Jak hlasitý student v hovoru bývá.
  double get studentLevel => _background.studentLevel;

  /// Hlasitost rádia nebo cizí řeči v pozadí (null, když nic nezní).
  double? get backgroundLevel => _background.backgroundLevel;

  /// Hlasitosti v místnosti pro log, jednou za deset vteřin zvuku; jinak null.
  String? takeLevelReport() => _background.takeReport();

  /// Hlasitost nutná pro zahájení řeči (min. 0.072, s odstupem od šumu a zvuku v pozadí;
  /// první vteřiny hovoru víc, viz [BackgroundSoundGate]).
  double get startThreshold => math.max(math.max(0.072, _noiseFloor + 0.020), _background.startThreshold);

  /// Hlasitost nutná pro udržení již detekované řeči.
  double get holdThreshold => math.max(math.max(_minHoldThreshold, _noiseFloor + 0.008), _background.holdThreshold);

  /// Zařadí hlasitost dalšího bloku dlouhého [durationMs].
  ///
  /// S [adaptNoiseFloor] se tichý blok (pod 0.065) započítá do odhadu šumu;
  /// volající to povolí jen při poslechu, když student nemluví, aby jeho hlas
  /// neposouval práh nahoru.
  VoiceLevel classify(double volume, {required int durationMs, required bool adaptNoiseFloor}) {
    _background.add(volume, durationMs);
    if (adaptNoiseFloor && volume < 0.065) {
      _noiseFloor = _noiseFloor * 0.95 + volume * 0.05;
    }
    if (volume >= startThreshold) return VoiceLevel.speech;
    if (volume < holdThreshold) return VoiceLevel.silence;
    return VoiceLevel.sustain;
  }

  /// Započítá [durationMs] hlasu (blok řeči, nebo doznívání po ní). Vrátí true, jakmile
  /// hlas trvá souvisle aspoň [minSpeechMs] – krátký ruch (klepnutí, nádech, dozvuk
  /// reproduktoru) řeč nezačne. Živý přepis takový ruch přepisoval jako „¿Qué?“.
  bool addVoiced(int durationMs, {required int minSpeechMs}) {
    _voicedMs += durationMs;
    return _voicedMs >= minSpeechMs;
  }

  /// Běží souvislý hlas: začal blokem řeči a ještě ho nepřerušilo ticho.
  bool get isVoicing => _voicedMs > 0;

  /// Délka právě běžícího souvislého hlasu.
  int get voicedMs => _voicedMs;

  /// Ticho přerušilo souvislý hlas.
  void resetVoiced() => _voicedMs = 0;

  /// Výchozí stav pro novou lekci.
  void reset() {
    _background.reset();
    _noiseFloor = initialNoiseFloor;
    _voicedMs = 0;
  }
}
