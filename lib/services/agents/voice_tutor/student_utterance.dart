import 'dart:async';
import 'dart:typed_data';
import '../../../data/models/chat_message.dart';
import '../../gemini/live_caption_client.dart';
import '../../gemini/speech_transcription_service.dart';

/// Jedna replika studenta mezi `activityStart` a `activityEnd`.
///
/// Drží její zvuk pro opravný přepis a tři přepisy: průběžný (roste už během řeči), živý
/// z hlasového modelu (přijde po konci řeči, občas v jiném jazyce) a opravný (o chvíli
/// později a platí nejvíc). Do databáze se replika uloží jednou, až jsou známé poslední dva.
///
/// Text, který student jednou viděl, nezmizí: [shownText] ukáže jen to, co už [finalText]
/// nezahodí.
class StudentUtterance {
  /// Nejdelší zvuk, který se posílá k opravnému přepisu (2 minuty PCM 16-bit, 16 kHz).
  static const int maxAudioBytes = 120 * 32000;

  final int sessionId;
  final BytesBuilder _audio = BytesBuilder(copy: false);
  bool _audioTooLong = false;
  final Completer<void> _settled = Completer<void>();

  /// Kdy student domluvil (čas uložení repliky, aby byla v přepisu před odpovědí tutora).
  DateTime? endedAt;

  /// Poslední replika tutora před touto, jako kontext pro opravný přepis.
  String? previousTutorLine;

  /// Poslední repliky tutora před touto (i rozmluvená). Výraz z kartičky, který v nich
  /// zazněl, student jen zopakoval, takže kartičku nesplní.
  List<String> recentTutorLines = const [];

  /// Úseky průběžného přepisu od posledního [reopen]. Prázdné, když přepis neběží.
  final List<LiveCaption> captions = [];

  /// Živý přepis z hlasového modelu od posledního [reopen].
  String liveText = '';

  // Co z repliky student viděl před odmlkou, po které začal mluvit dál (viz [reopen])
  String _earlierText = '';

  /// Opravný přepis: null = nedoběhl nebo selhal, prázdný = v nahrávce není řeč.
  String? correctedText;
  bool correctionDone = false;

  /// Živý přepis je úplný (tutor začal odpovídat, nebo spojení skončilo).
  bool liveDone = false;

  /// Bublina repliky v UI.
  ChatMessage? message;

  /// Kam bublinu vložit, když živý přepis nepřišel vůbec (před odpověď tutora).
  int? insertIndex;

  bool saved = false;

  /// Kolik souvislého hlasu replika zatím má (krátké repliky se před odesláním ověřují).
  int voicedMs = 0;

  // Pořadí opravného přepisu; výsledek staršího přepisu po znovuotevření repliky se zahodí.
  int _correctionRound = 0;

  // Zvuk nahraný před odesláním serveru (krátká replika čeká na ověření, že jde o řeč).
  final List<List<int>> _unsent = [];

  // Ověření krátké repliky opravným přepisem; při další řeči se zruší.
  Future<String?>? _verification;
  int _verificationRound = 0;

  StudentUtterance({required this.sessionId});

  void addAudio(List<int> chunk) {
    if (_audioTooLong) return;
    if (_audio.length + chunk.length > maxAudioBytes) {
      _audioTooLong = true;
      return;
    }
    _audio.add(chunk);
  }

  /// Nahraje blok zvuku, který se serveru pošle, až replika projde ověřením.
  void addUnsent(List<int> chunk) {
    addAudio(chunk);
    _unsent.add(chunk);
  }

  /// Vrátí dosud neodeslané bloky (od nejstaršího) a zapomene je.
  List<List<int>> takeUnsent() {
    final chunks = List<List<int>>.of(_unsent);
    _unsent.clear();
    return chunks;
  }

  /// Rozběhnuté ověření, že krátká replika je řeč (výsledek jako u opravného přepisu).
  Future<String?>? get verification => _verification;
  int get verificationRound => _verificationRound;

  void startVerification(Future<String?> verification) {
    _verificationRound++;
    _verification = verification;
  }

  /// Student mluví dál: ověření z předchozí pauzy už neplatí.
  void cancelVerification() {
    if (_verification == null) return;
    _verificationRound++;
    _verification = null;
  }

  bool isVerificationCurrent(int round) => _verification != null && round == _verificationRound;

  /// Celý dosavadní zvuk k opravnému přepisu; prázdný, když replika byla moc dlouhá.
  Uint8List audioBytes() => _audioTooLong ? Uint8List(0) : _audio.toBytes();

  /// Student mluví dál dřív, než tutor odpověděl: model to bere jako jeden tah,
  /// takže replika pokračuje a opravný přepis se udělá znovu z celého zvuku. Text, který
  /// už je vidět, zůstane a další řeč se připojí za něj.
  void reopen() {
    final shown = shownText;
    if (shown.isNotEmpty) {
      _earlierText = shown;
      liveText = '';
      captions.clear();
    }
    endedAt = null;
    correctedText = null;
    correctionDone = false;
    _correctionRound++;
  }

  /// Začne nový opravný přepis a vrátí jeho pořadí pro [isCurrentRound].
  int beginCorrection() => ++_correctionRound;

  bool isCurrentRound(int round) => round == _correctionRound;

  String get _captionText => captions.map((caption) => caption.text).fold('', joinSpeech);

  /// Text bez opravného přepisu: průběžný, a když chybí, živý.
  String get _heardText => joinSpeech(_earlierText, _captionText.isEmpty ? liveText : _captionText);

  /// Jako [_heardText], ale bez krátkého živého přepisu. Živý přepis si na ruch (nádech,
  /// klepnutí) vymýšlí „¿Qué?“, průběžný na něj neposílá nic.
  String get _certainText {
    final liveOnly = _captionText.isEmpty;
    return liveOnly && SpeechTranscriptionService.wordCount(liveText) <= 2 ? _earlierText : _heardText;
  }

  /// Text do chatu. Dokud není opravný přepis hotový, krátký živý přepis se neukáže:
  /// když z ruchu vzniklo „sujeito“ (lekce 47), bublina za tři vteřiny zase zmizela.
  String get shownText => correctionDone ? finalText : _certainText;

  /// Text k uložení: opravný přepis, a když chybí, průběžný nebo živý.
  ///
  /// Když opravný přepis v nahrávce řeč neslyšel, platí [_certainText]: krátký živý přepis
  /// bývá výmysl, u delšího nebo průběžného se spíš spletl opravný přepis.
  ///
  /// Podezřele krátký opravný přepis dlouhé nahrávky (viz
  /// [SpeechTranscriptionService.isSuspiciouslyShort]) prohraje s delším textem.
  /// Služba ho vrátí, když ho žádný jiný model nepřekoná, a 24. 11. (lekce 39) tak
  /// „He will help us with redesign Power BI reports.“ z 12 s zvuku nahradilo jen „he“.
  String get finalText {
    final corrected = correctedText?.trim();
    if (!correctionDone || corrected == null) return _heardText;
    if (corrected.isEmpty) return _certainText;
    final heard = _heardText;
    final cutShort = SpeechTranscriptionService.isSuspiciouslyShort(corrected, _audioLength) &&
        SpeechTranscriptionService.wordCount(heard) > SpeechTranscriptionService.wordCount(corrected);
    return cutShort ? heard : corrected;
  }

  int get _audioLength => _audioTooLong ? maxAudioBytes : _audio.length;

  bool get readyToSave => correctionDone && liveDone && !saved;

  /// Dokončí se, až je replika uložená (nebo zahozená).
  Future<void> get settled => _settled.future;

  void markSettled() {
    if (!_settled.isCompleted) _settled.complete();
  }
}
