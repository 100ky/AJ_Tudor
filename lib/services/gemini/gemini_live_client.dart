import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:web_socket_channel/web_socket_channel.dart';
import '../../core/utils/logger.dart';
import '../audio/audio_playback_service.dart';
import 'live_activity_gate.dart';
import 'live_protocol.dart';
import 'live_session_continuity.dart';

/// Klient pro obousměrnou real-time komunikaci s Gemini Live API přes WebSocket.
///
/// Drží spojení (navázání, obnovení po výpadku s rostoucí prodlevou), posílá zvuk a text
/// studenta a události ze serveru předává agentovi přes callbacky. Jak zprávy vypadají,
/// ví `live_protocol.dart`.
class GeminiLiveClient {
  /// Aktivní WebSocket kanál pro bidi-streamování.
  WebSocketChannel? _channel;

  /// Subscription pro stream WebSocketu (nutné pro explicitní odhlášení před zavřením).
  StreamSubscription? _channelSubscription;

  /// Časovač pro plánovaný pokus o znovupřipojení.
  Timer? _reconnectTimer;

  /// Za jak dlouho se spojení musí otevřít a server potvrdit nastavení.
  static const Duration setupTimeout = Duration(seconds: 10);

  /// Hlídá [setupTimeout] navazovaného spojení.
  Timer? _setupTimer;

  /// API klíč pro autentizaci vůči Gemini.
  final String _apiKey;

  /// Služba pro přehrávání přijatých audio dat.
  final AudioPlaybackService _playbackService;
  
  // Reconnect logika a stavové proměnné
  int _reconnectAttempts = 0;
  final int _maxReconnectAttempts = 5;

  /// Za jak dlouho se naváže nové spojení, když server odmítl nastavení předchozího.
  static const Duration _refusedSetupRetryDelay = Duration(milliseconds: 300);
  bool _isManualDisconnect = false;
  bool _isReconnecting = false;
  bool _isSetupComplete = false;
  String? _lastModelName;
  String? _lastSystemPrompt;
  String _lastVoiceName = 'Puck';

  // Pocitadlo po sobe jdoucich ridicich tokenu (ochrana pred zaseknutim v loopu)
  int _consecutiveControlTokens = 0;

  // Tutor odpovídá (přišel zvuk nebo text a konec tahu ještě ne) a student ho ztišil
  bool _tutorTurnOpen = false;
  bool _turnSilenced = false;

  // Další řeč studenta odejde až po potvrzení konce předchozí (viz LiveActivityGate)
  late final LiveActivityGate _activityGate = LiveActivityGate(
    send: _safeSend,
    onEndUnconfirmed: () => onActivityEndUnconfirmed?.call(),
  );

  // Odchozí zprávy místo WebSocketu (testy)
  void Function(String message)? _testSink;

  /// Vrací [bool] vyjadřující, zda je klient momentálně připojen a nemá aktivní pokusy o reconnect.
  bool get isConnected => _channel != null && _isSetupComplete && _reconnectAttempts == 0 && !_isReconnecting;

  /// Při pozastaveném hovoru se příchozí audio tutora nepřehrává (přepis se dál přijímá).
  bool muteOutput = false;

  // Callbacky pro předávání událostí do UI/agenta
  
  /// Vyvoláno při přijetí části textové odpovědi od tutora.
  Function(String)? onTextReceived;

  /// Vyvoláno při dokončení přepisu řeči uživatele (STT - Speech to Text).
  Function(String)? onUserTranscriptReceived;

  /// Vyvoláno při zahájení příjmu audia od tutora.
  Function()? onAudioReceived;

  /// Vyvoláno, když tutor dokončí svůj promluvový blok (turn complete).
  Function()? onTurnComplete;

  /// Vyvoláno místo [onTurnComplete], když skončí tah ztišený přes [silenceCurrentTurn].
  void Function()? onSilencedTurnComplete;

  /// Vyvoláno při jakékoliv chybě v komunikaci.
  Function(String)? onError;

  /// Vyvoláno při změně stavu připojení (true = připojeno, false = odpojeno).
  Function(bool)? onConnectionStatusChanged;

  /// Vyvoláno, když server potvrdí úvodní nastavení: od té chvíle je [isConnected] true
  /// a spojení přijímá zprávy (po prvním připojení i po každém obnovení).
  void Function()? onSetupComplete;

  /// Vyvolano, když uživatel přeruší mluvení modelu (interruption).
  Function()? onInterrupted;

  /// Vyvoláno, když server nepotvrdil konec řeči studenta ani za [LiveActivityGate.ackTimeout]:
  /// tah se nejspíš ztratil a odpověď na něj nepřijde.
  void Function()? onActivityEndUnconfirmed;

  /// Konstruktor vyžadující API klíč a instanci služby přehrávání zvuku.
  ///
  /// [connectChannel] otevírá WebSocket; testy jím podstrčí vlastní kanál bez sítě.
  GeminiLiveClient(
    this._apiKey,
    this._playbackService, {
    WebSocketChannel Function(Uri uri)? connectChannel,
  }) : _connectChannel = connectChannel ?? WebSocketChannel.connect;

  final WebSocketChannel Function(Uri uri) _connectChannel;

  // Souvislý hovor: token pro navázání na hovor a zkracování kontextu
  final LiveSessionContinuity _continuity = LiveSessionContinuity();

  /// Souvislý hovor (viz [LiveSessionContinuity]): po výpadku se nové spojení
  /// přihlásí tokenem a server v hovoru pokračuje, místo aby dostal jen textové shrnutí.
  /// Nastavuje agent před [connect].
  bool get sessionContinuity => _continuity.enabled;
  set sessionContinuity(bool enabled) => _continuity.enabled = enabled;

  /// Aktuální spojení navázalo tokenem na předchozí, takže server hovor zná a kontext
  /// není potřeba posílat znovu. Platí od první zprávy ze serveru.
  bool get resumedSession => _continuity.resumed;

  /// Zapomene token pro navázání na hovor: další spojení začne s prázdným kontextem.
  /// Agent to volá před obnovou spojení, když stav hovoru na serveru za navázání nestojí
  /// (model neodpovídá nebo se zacyklil).
  void forgetSession() => _continuity.forget();

  /// Bezpečně uzavře stávající kanál a zruší listener, aby nespouštěl onDone při úmyslném zavření.
  void _closeCurrentChannel() {
    _isSetupComplete = false;
    _setupTimer?.cancel();
    _endTutorTurn();
    // Rozpracovanou řeč nové spojení nezná (agent ji ukončí sám)
    _activityGate.reset();
    _channelSubscription?.cancel();
    _channelSubscription = null;
    try {
      _channel?.sink.close();
    } catch (_) {}
    _channel = null;
  }

  /// Naváže WebSocket spojení s Gemini Live API.
  ///
  /// [modelName] je model hovoru (`GeminiModels.defaultLiveModel`).
  /// [systemPrompt] předává instrukce pro chování tutora.
  /// [voiceName] určuje hlas pro syntézu řeči.
  /// [isReconnect] indikuje, zda jde o pokus o obnovení spadlého spojení.
  void connect({
    required String modelName,
    required String systemPrompt,
    String voiceName = 'Puck',
    bool isReconnect = false,
  }) {
    _isManualDisconnect = false;
    if (!isReconnect) {
      _reconnectAttempts = 0;
      _continuity.startLesson();
    }
    _isSetupComplete = false;
    _continuity.startConnection();
    _lastModelName = modelName;
    _lastSystemPrompt = systemPrompt;
    _lastVoiceName = voiceName;
    
    // Zrušíme jakýkoliv čekající reconnect timer
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    
    // Čištění starého spojení a jeho stream subscription, aby se nespustil falešný onDone
    _closeCurrentChannel();
    
    // Sestavení URI pro bidi-generate WebSocket.
    final uri = Uri.parse(
        'wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent?key=$_apiKey');
    
    // Maskovat API klíč v logu pro bezpečnost
    final maskedUri = uri.replace(queryParameters: {'key': '***'});
    L.i('Připojování k: $maskedUri');
    
    final channel = _connectChannel(uri);
    _channel = channel;
    _setupTimer = Timer(setupTimeout, _onSetupTimeout);

    // Naslouchání na příchozím streamu WebSocketu.
    _channelSubscription = channel.stream.listen(
      (message) {
        _reconnectAttempts = 0; // Resetujeme pokusy při úspěšném příjmu jakýchkoliv dat.
        _isReconnecting = false;
        _reconnectTimer?.cancel();
        _reconnectTimer = null;
        onConnectionStatusChanged?.call(true);

        // Diagnostické logování zpráv (pokud neobsahují obrovská binární data audia).
        if (message is String && !message.contains('inlineData') && !message.contains('inline_data')) {
          L.d('WebSocket PŘIJATO: $message');
        }
        _handleIncomingMessage(message);
      },
      onError: (error) {
        L.e('WebSocket CHYBA: $error');
        onConnectionStatusChanged?.call(false);
        _handleError(error.toString());
      },
      onDone: () {
        final code = channel.closeCode;
        final reason = channel.closeReason;
        L.w('WebSocket spojení UZAVŘENO. Code: $code, Reason: $reason');
        onConnectionStatusChanged?.call(false);

        // Pokud nebylo spojení zavřeno ručně uživatelem, pokusíme se o reconnect.
        if (!_isManualDisconnect) {
          // Server zavřel spojení s kódem ještě před potvrzením nastavení: odmítl ho.
          // Bez kódu jde o síť, a tu souvislý hovor naopak má překlenout.
          // Když se z nastavení něco ubralo, naváže se hned: server odpovídá, není na co
          // čekat, a mezi pokusy o připojení se to nepočítá (ubírat jde nejvýš třikrát).
          // Přetížený server nastavení neodmítl: zkusí se za chvíli znovu se vším. V lekci 43
          // kvůli přetížení hovor přišel o zkracování kontextu.
          final overloaded = reason != null && reason.contains('high demand');
          if (!_isSetupComplete && code != null && !overloaded && _continuity.degrade('$code $reason')) {
            _reconnectSoon(_refusedSetupRetryDelay);
            return;
          }
          _attemptReconnect();
        }
      },
    );

    // Odešleme SETUP zprávu až po plném otevření WebSocket kanálu.
    channel.ready.then((_) {
      if (_channel == channel) {
        _sendSetupMessage(modelName, systemPrompt, voiceName);
      }
    }).catchError((e) {
      L.e('WebSocket se nepodařilo otevřít: $e');
      // Pozdní chyba opuštěného spojení (vypršel čas, hovor skončil) nesmí zavřít to nové
      if (_channel == channel) _attemptReconnect();
    });
  }

  /// Spojení se včas neotevřelo, nebo server nepotvrdil nastavení. Samo se nezavře
  /// (mobilní síť bez odezvy) a hovor by na něj čekal bez konce.
  void _onSetupTimeout() {
    L.w('Spojení není ani po ${setupTimeout.inSeconds} s připravené, navážu ho znovu.');
    _closeCurrentChannel();
    onConnectionStatusChanged?.call(false);
    _attemptReconnect();
  }

  /// Naplánuje další pokus o připojení s rostoucí prodlevou, vždy jen jeden naráz.
  void _attemptReconnect() {
    if (_isManualDisconnect) return;
    _setupTimer?.cancel();
    if (_reconnectTimer != null && _reconnectTimer!.isActive) {
      L.d('Reconnect timer již běží, přeskakuji duplicitní plánování.');
      return;
    }
    
    if (_reconnectAttempts < _maxReconnectAttempts && _lastModelName != null && _lastSystemPrompt != null) {
      _reconnectAttempts++;
      _isReconnecting = true;
      // Prodleva mezi pokusy: 2, 4, 6, 8 a 10 s
      final delay = Duration(seconds: _reconnectAttempts * 2);
      L.i('Pokus o znovupřipojení č. $_reconnectAttempts za ${delay.inSeconds}s...');
      
      _reconnectTimer = Timer(delay, () {
        if (!_isManualDisconnect) _connectAgain();
      });
    } else if (_reconnectAttempts >= _maxReconnectAttempts) {
      _isReconnecting = false;
      L.e('Nepodařilo se obnovit spojení po $_maxReconnectAttempts pokusech.');
      onError?.call('Nepodařilo se obnovit spojení po $_maxReconnectAttempts pokusech.');
    }
  }

  /// Naváže spojení znovu za [delay], aniž by se to počítalo mezi pokusy o připojení.
  void _reconnectSoon(Duration delay) {
    _isReconnecting = true;
    _setupTimer?.cancel();
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(delay, () {
      if (!_isManualDisconnect) _connectAgain();
    });
  }

  /// Naváže spojení se stejným modelem, promptem a hlasem jako naposledy.
  void _connectAgain() {
    final modelName = _lastModelName;
    final systemPrompt = _lastSystemPrompt;
    if (modelName == null || systemPrompt == null) return;
    connect(modelName: modelName, systemPrompt: systemPrompt, voiceName: _lastVoiceName, isReconnect: true);
  }

  /// Vyhodnocuje chybové kódy a zprávy z WebSocketu.
  void _handleError(String errorMsg) {
    if (errorMsg.contains('429')) {
      onError?.call('Překročena kvóta API (Rate limit). Zkuste to za chvíli.');
    } else if (errorMsg.contains('1008')) {
      L.w('GoAway detekován (kód 1008). Automatický reconnect se spustí z onDone.');
    } else {
      L.e('WebSocket CHYBA (nevyhazuji do UI, spoléhám na auto-reconnect): $errorMsg');
    }
  }

  /// Odešle úvodní nastavení hovoru. Dokud ho server nepotvrdí, nic dalšího se neposílá.
  void _sendSetupMessage(String modelName, String systemPrompt, String voiceName) {
    final setup = jsonEncode(liveSetupMessage(
      modelName: modelName,
      systemPrompt: systemPrompt,
      voiceName: voiceName,
      extraFields: _continuity.setupFields(),
    ));
    // Token pro navázání na hovor do logu nepatří
    final handle = _continuity.handleInSetup;
    L.d('Odesílám SETUP: ${handle == null ? setup : setup.replaceAll(handle, '***')}');
    _safeSend(setup);
  }

  /// Bezpečně odešle textová data do WebSocketu s ošetřením výjimek při rozpadlém spojení.
  void _safeSend(String data) {
    final testSink = _testSink;
    if (testSink != null) {
      testSink(data);
      return;
    }
    if (_channel == null) return;
    try {
      _channel?.sink.add(data);
    } catch (e) {
      L.w('Chyba při odesílání do WebSocketu: $e');
    }
  }

  /// Odešle raw audio data (PCM 16-bit, 16kHz) zakódovaná do Base64.
  void sendAudioChunk(List<int> pcm16Data) {
    if (!_canSendRealtime) return;
    _activityGate.sendAudio(jsonEncode(liveAudioMessage(pcm16Data)));
  }

  /// Ohlásí začátek řeči studenta (ruční detekce řeči). Zvuk poslaný potom patří
  /// do jeho tahu; rozpracovanou odpověď modelu to přeruší.
  ///
  /// Dokud server nepotvrdí konec předchozí řeči, začátek i se zvukem čeká ([LiveActivityGate]).
  /// Vrátí false, když spojení není připravené a zpráva se neposlala.
  bool sendActivityStart() => _sendActivity(start: true);

  /// Ohlásí konec řeči studenta: model začne odpovídat na to, co student řekl.
  bool sendActivityEnd() {
    _turnSilenced = false; // odpověď na tuhle řeč už má zaznít
    return _sendActivity(start: false);
  }

  /// Ztiší tutora do konce jeho tahu: zbytek odpovědi se nepřehraje ani neukáže.
  ///
  /// Server o ztišení neví a odpověď posílá dál. Dřív proto tutor po klepnutí na vlnu
  /// za chvilku zase promluvil a mikrofon studenta neposlouchal. Další odpověď už zazní;
  /// když server tu současnou celou poslal, není co ztišit.
  void silenceCurrentTurn() => _turnSilenced = _tutorTurnOpen;

  /// Tah tutora skončil. Vrátí, jestli byl ztišený.
  bool _endTutorTurn() {
    final silenced = _turnSilenced;
    _tutorTurnOpen = false;
    _turnSilenced = false;
    return silenced;
  }

  bool get _canSendRealtime =>
      (_channel != null || _testSink != null) && !_isReconnecting && _isSetupComplete;

  bool _sendActivity({required bool start}) {
    if (!_canSendRealtime) return false;
    _activityGate.sendActivity(start: start);
    return true;
  }

  /// Odchozí zprávy jdou do [sink] místo WebSocketu a klient se chová jako připojený (testy).
  @visibleForTesting
  void attachSinkForTesting(void Function(String message) sink) {
    _testSink = sink;
    _isSetupComplete = true;
  }

  /// Odešle text od uživatele (psaní na klávesnici, zahájení lekce), model na něj odpoví.
  void sendText(String text) {
    if (_channel == null) return;
    _turnSilenced = false;
    _safeSend(jsonEncode(liveTextMessage(role: 'user', text: text, turnComplete: true)));
  }

  /// Odešle textový obsah do kontextu relace bez vyvolání odpovědi modelu.
  ///
  /// Slouží pro mid-session updates – tiché injektování instrukcí (např. změna tématu,
  /// obnova kontextu po reconnectu) do aktivního WebSocket spojení.
  /// S [turnComplete] nastaveným na `false` model instrukci absorbuje a čeká na další
  /// audio vstup od uživatele, místo aby okamžitě generoval odpověď.
  void sendClientContent({
    required String role,
    required String text,
    bool turnComplete = false,
  }) {
    if (_channel == null) return;
    if (turnComplete) _turnSilenced = false;
    L.i('Odesílám mid-session ClientContent (role: $role, turnComplete: $turnComplete)');
    _safeSend(jsonEncode(liveTextMessage(role: role, text: text, turnComplete: turnComplete)));
  }

  /// Zpracuje zprávu, jako by přišla ze serveru (testy bez WebSocketu).
  @visibleForTesting
  void handleMessageForTesting(dynamic message) => _handleIncomingMessage(message);

  /// Rozebere zprávu serveru a její události zpracuje po řadě.
  void _handleIncomingMessage(dynamic message) {
    try {
      final String text;
      if (message is String) {
        text = message;
      } else if (message is List<int>) {
        text = utf8.decode(message);
      } else {
        return;
      }

      final data = jsonDecode(text) as Map;
      L.d('WebSocket KEYS: ${data.keys.toList()}');
      final content = data['serverContent'] ?? data['server_content'];
      if (content is Map) L.d('serverContent sub-keys: ${content.keys.toList()}');

      parseLiveServerMessage(data).forEach(_handleServerEvent);
    } catch (e, stack) {
      L.e('Chyba zpracování zprávy', e, stack);
    }
  }

  void _handleServerEvent(LiveServerEvent event) {
    switch (event) {
      case LiveVoiceActivity(:final data):
        L.vad('Gemini server VAD detekoval hlasovou aktivitu: $data');
        _activityGate.onServerVoiceActivity(data);

      case LiveSignal.setupComplete:
        L.i('✅ Gemini Live Setup úspěšně dokončen (setupComplete).');
        _setupTimer?.cancel();
        _isSetupComplete = true;
        onSetupComplete?.call();

      case LiveServerError(:final message):
        L.e('Gemini API Error: $message');
        // Chyba ještě před potvrzením nastavení: server odmítl pole souvislého hovoru.
        // Místo konce lekce se spojení naváže znovu bez nich.
        if (!_isSetupComplete && _continuity.degrade(message)) {
          forceReconnect();
        } else {
          onError?.call(message);
        }

      case LiveTokenUsage(:final total, :final details):
        L.d('UsageMetadata: $total tokenů spotřebováno. Rozpis: $details');

      case LiveSignal.interrupted:
        L.w('Detekováno přerušení ze strany serveru (uživatel skočil do řeči).');
        _endTutorTurn();
        _playbackService.interrupt();
        onInterrupted?.call();

      case LiveStudentTranscript(:final text):
        L.i('STT (Uživatel): $text');
        L.i('🗣️ [STT Uživatel]: "$text"');
        onUserTranscriptReceived?.call(text);

      case LiveTutorTranscript(:final text):
        L.d('STT (Tutor kousek): $text');
        L.d('🤖 [STT Tutor]: "$text"');
        _onTutorText(text);

      case LiveTutorText(:final text):
        L.i('Text z modelTurn: $text');
        _onTutorText(text);

      case LiveTutorAudio(:final pcm):
        _consecutiveControlTokens = 0; // skutečný zvuk: model není zaseknutý
        _tutorTurnOpen = true;
        if (_turnSilenced) return;
        onAudioReceived?.call();
        // Při pauze hovoru se zvuk nepřehraje
        if (!muteOutput) _playbackService.playPcmData(pcm);

      case LiveSignal.turnComplete:
        L.i('TurnComplete signál přijat.');
        if (_endTutorTurn()) {
          onSilencedTurnComplete?.call();
        } else {
          onTurnComplete?.call();
        }

      case LiveSignal.generationComplete:
        L.d('GenerationComplete signál přijat.');

      // Token pro navázání na hovor (používá se jen se zapnutým souvislým hovorem)
      case LiveSessionResumption(:final data):
        _continuity.onServerUpdate(data);

      // Server spojení brzy zavře: naváže se nové dřív, než k tomu dojde
      case LiveSignal.goAway:
        L.w('GoAway signál přijat od serveru. Proaktivně spouštím čistý reconnect...');
        forceReconnect();
    }
  }

  void _onTutorText(String text) {
    _tutorTurnOpen = true;
    final cleanText = _processTextAndDetectStuck(text);
    if (cleanText.isNotEmpty && !_turnSilenced) onTextReceived?.call(cleanText);
  }

  /// Filtruje ridici tokeny a detekuje pripadne zacykleni modelu.
  String _processTextAndDetectStuck(String text) {
    final controlTokenRegex = RegExp('<' 'ctrl\\d+>');
    final matches = controlTokenRegex.allMatches(text);
    
    if (matches.isNotEmpty) {
      _consecutiveControlTokens += matches.length;
      L.w('Detekovan control token v textu z Gemini. Celkem po sobe: $_consecutiveControlTokens');
      
      if (_consecutiveControlTokens >= 5) {
        L.e('Detekovano zaseknuti Gemini Live API (prilis mnoho control tokenu). Spoustim forceReconnect...');
        _consecutiveControlTokens = 0; // reset
        // Zacyklený hovor nemá smysl obnovovat i se stavem na serveru
        forgetSession();
        forceReconnect();
      }
    }
    
    final cleanText = text.replaceAll(controlTokenRegex, '');
    if (cleanText.trim().isNotEmpty) {
      // Pokud mame regulerni netridici text, resetujeme pocitadlo
      _consecutiveControlTokens = 0;
    }
    return cleanText;
  }

  /// Vynutí restartování spojení (zavře socket a okamžitě spustí nové připojení bez souběhu).
  void forceReconnect() {
    L.w('WebSocket: Vynucený reconnect...');
    _isManualDisconnect = false;
    _reconnectAttempts = 0;
    _isReconnecting = false;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _closeCurrentChannel();
    // Agent se o výpadku dozví stejně jako u spadlého spojení: rozpracovanou řeč ukončí
    // a po připojení obnoví kontext hovoru (jinak by nové spojení znalo jen systémový prompt)
    onConnectionStatusChanged?.call(false);

    _connectAgain();
  }

  /// Ručně odpojí klienta a zruší všechny probíhající operace.
  void disconnect() {
    _isManualDisconnect = true;
    _isReconnecting = false;
    _continuity.forget();
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _closeCurrentChannel();
  }
}
