import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:web_socket_channel/web_socket_channel.dart';

import '../../core/gemini_models.dart';
import '../../core/utils/logger.dart';
import 'live_activity_gate.dart';
import 'live_protocol.dart';

/// Spojí dvě části přepisu řeči jednou mezerou.
String joinSpeech(String before, String after) => '${before.trim()} ${after.trim()}'.trim();

/// Přepis jednoho úseku řeči studenta. Text přibývá, zatímco student mluví.
class LiveCaption {
  String _settled = '';
  String _interim = '';

  /// Co zatím zaznělo.
  String get text => joinSpeech(_settled, _interim);

  /// Uzavře dosavadní odhad konečným zněním [text]; bez něj platí odhad sám.
  void _settle([String text = '']) {
    _settled = joinSpeech(_settled, text.isEmpty ? _interim : text);
    _interim = '';
  }
}

/// Průběžný přepis řeči studenta: text přichází, už když mluví.
///
/// Hlasový model tutora přepis studenta pošle až po konci jeho řeči, proto má přepis vlastní
/// spojení s modelem [GeminiModels.liveCaption] a dostává stejný zvuk jako tutor.
///
/// Hovor na něm nezávisí. Když spojení nejde navázat, text studenta se ukáže až po konci
/// řeči. Spojení se naváže samo, jakmile je co přepisovat, takže nevadí, že ho server po
/// deseti minutách nebo při nečinnosti zavře: dosavadní text zůstane a přepis pokračuje.
class LiveCaptionClient {
  LiveCaptionClient(this._apiKey, {WebSocketChannel Function(Uri uri)? connectChannel})
      : _connectChannel = connectChannel ?? WebSocketChannel.connect;

  final String _apiKey;
  final WebSocketChannel Function(Uri uri) _connectChannel;

  /// Student mluví anglicky a česky, často obojím v jedné větě.
  static const List<String> _languages = ['en-US', 'cs-CZ'];

  /// Za jak dlouho musí být spojení připravené. Pozdější text by už řeč nedohonil.
  static const Duration _setupTimeout = Duration(seconds: 5);

  /// Po kolika nezdarech za sebou se to v tomto hovoru už nezkouší.
  static const int _maxFailures = 3;

  /// Text úseku se změnil.
  void Function(LiveCaption caption)? onChanged;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  bool _ready = false;
  Timer? _setupTimer;

  // Nezdary od posledního přijatého textu; další pokus se po druhém z nich chvíli odloží
  int _failures = 0;
  Timer? _retryDelay;

  /// Úsek, který student právě říká.
  LiveCaption? _current;

  /// Začátek současného úseku už v tomto spojení odešel (nebo čeká, až bude připravené).
  bool _currentStarted = false;

  /// Co se pošle, jakmile server potvrdí nastavení spojení.
  final List<void Function()> _waiting = [];

  /// Úseky, ke kterým server ještě může poslat text, od nejstaršího.
  final Queue<LiveCaption> _open = Queue();

  late final LiveActivityGate _gate = LiveActivityGate(
    send: _send,
    onEndUnconfirmed: _closeOldest,
    logsActivity: false,
  );

  /// Naváže spojení předem, ať první slova hovoru nečekají na připojení.
  void connect() => _ensureConnection();

  /// Student začal mluvit: další zvuk patří novému úseku.
  LiveCaption start() {
    end();
    return _current = LiveCaption();
  }

  /// Zvuk studenta (PCM 16 bit, 16 kHz). Mimo úsek se zahodí.
  void addAudio(List<int> pcm16) {
    final caption = _current;
    if (caption == null || !_ensureConnection()) return;
    if (!_currentStarted) {
      _currentStarted = true;
      _whenReady(() {
        _open.add(caption);
        _gate.sendActivity(start: true);
      });
    }
    _whenReady(() => _gate.sendAudio(jsonEncode(liveAudioMessage(pcm16))));
  }

  /// Student domluvil. Konečné znění úseku ještě chvíli dobíhá.
  void end() {
    if (_currentStarted) _whenReady(() => _gate.sendActivity(start: false));
    _current = null;
    _currentStarted = false;
  }

  /// Konec hovoru. Další hovor začne bez nezdarů z tohoto.
  void disconnect() {
    _current = null;
    _dropConnection();
    _failures = 0;
    _retryDelay?.cancel();
  }

  /// Zajistí spojení (stačí i navazované). False, když se teď navázat nedá.
  bool _ensureConnection() {
    if (_channel != null) return true;
    if (_failures >= _maxFailures || (_retryDelay?.isActive ?? false)) return false;

    final channel = _connectChannel(liveSocketUri(_apiKey));
    _channel = channel;
    _setupTimer = Timer(_setupTimeout, () => _onLost('není připravené ani po ${_setupTimeout.inSeconds} s'));
    _subscription = channel.stream.listen(
      _onMessage,
      onError: (Object error) => _onLost('$error'),
      onDone: () => _onLost('server ho zavřel (${channel.closeCode} ${channel.closeReason ?? ''})'),
    );
    channel.ready.then((_) {
      if (_channel != channel) return;
      _send(jsonEncode(liveCaptionSetupMessage(modelName: GeminiModels.liveCaption, languageCodes: _languages)));
    }).catchError((Object error) {
      // Pozdní chyba opuštěného spojení nesmí zavřít to nové
      if (_channel == channel) _onLost('nepodařilo se otevřít: $error');
    });
    return true;
  }

  void _onMessage(dynamic message) {
    try {
      final text = message is String ? message : utf8.decode(message as List<int>);
      parseLiveServerMessage(jsonDecode(text) as Map).forEach(_onEvent);
    } catch (e) {
      L.w('Průběžný přepis: nečitelná zpráva serveru: $e');
    }
  }

  void _onEvent(LiveServerEvent event) {
    switch (event) {
      case LiveSignal.setupComplete:
        L.d('Průběžný přepis: spojení je připravené.');
        _setupTimer?.cancel();
        _ready = true;
        final waiting = List.of(_waiting);
        _waiting.clear();
        for (final send in waiting) {
          send();
        }
      case LiveStudentInterim(:final text):
        _update((caption) => caption._interim = _withoutFillers(text));
      case LiveStudentTranscript(:final text):
        _update((caption) => caption._settle(_withoutFillers(text)));
      case LiveVoiceActivity(:final data):
        if (data is Map && data['type'] == 'ACTIVITY_END') _closeOldest();
        _gate.onServerVoiceActivity(data);
      case LiveServerError(:final message):
        _onLost(message);
      case LiveSignal.goAway:
        // Mezi úseky se spojení vymění hned, uprostřed řeči až ho server zavře
        if (_current == null) _dropConnection();
      default:
        break;
    }
  }

  /// Text ze serveru patří nejstaršímu úseku, jehož konec server ještě nepotvrdil.
  void _update(void Function(LiveCaption caption) change) {
    final caption = _open.firstOrNull;
    if (caption == null) return;
    _failures = 0;
    final before = caption.text;
    change(caption);
    if (caption.text != before) onChanged?.call(caption);
  }

  void _closeOldest() {
    if (_open.isNotEmpty) _open.removeFirst()._settle();
  }

  /// Spojení skončilo. Nečinné server zavírá běžně; když student zrovna mluví nebo se
  /// spojení ani nepřipravilo, počítá se to jako nezdar.
  void _onLost(String reason) {
    final failed = !_ready || _current != null;
    _dropConnection();
    if (!failed) {
      L.d('Průběžný přepis: spojení skončilo, $reason.');
      return;
    }
    _failures++;
    if (_failures >= _maxFailures) {
      L.w('Průběžný přepis: spojení $reason. Do konce hovoru se text studenta ukáže až po jeho řeči.');
      return;
    }
    L.w('Průběžný přepis: spojení $reason.');
    if (_failures > 1) _retryDelay = Timer(const Duration(seconds: 2), () {});
  }

  /// Zavře spojení. Text úseků zůstane, rozmluvený úsek naváže v dalším spojení.
  void _dropConnection() {
    _setupTimer?.cancel();
    _subscription?.cancel();
    _subscription = null;
    // Zavření i jeho případná chyba (spojení se nikdy neotevřelo) už nikoho nezajímají
    _channel?.sink.close().ignore();
    _channel = null;
    _ready = false;
    _currentStarted = false;
    _waiting.clear();
    _gate.reset();
    for (final caption in _open) {
      caption._settle();
    }
    _open.clear();
  }

  void _whenReady(void Function() send) => _ready ? send() : _waiting.add(send);

  /// Chyba odesílání se nesmí dostat ven: stejný blok zvuku hned potom jde tutorovi.
  void _send(String json) {
    try {
      _channel?.sink.add(json);
    } catch (e) {
      L.w('Průběžný přepis: zprávu se nepodařilo odeslat: $e');
    }
  }
}

final RegExp _filler = RegExp(r'(^|\s)(?:u+m+|u+h+|er+m*|eh+m*|h+m+)[,.…]*(?=\s|$)', caseSensitive: false);

/// Odhad bez hezitačních zvuků. Model je střídavě píše a vynechává („Um, I“, „I like“,
/// „Um, I like playing“) a celý řádek na displeji by přitom poskakoval.
String _withoutFillers(String text) {
  final kept = text.replaceAll(_filler, '').trim();
  if (kept.isEmpty || kept == text.trim()) return kept;
  return _filler.matchAsPrefix(text.trimLeft()) == null ? kept : kept[0].toUpperCase() + kept.substring(1);
}
