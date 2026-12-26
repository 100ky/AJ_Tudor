import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:aj_tudor/services/audio/audio_playback_service.dart';
import 'package:aj_tudor/services/gemini/gemini_live_client.dart';
import 'package:aj_tudor/services/gemini/live_session_continuity.dart';

class _MockPlayback extends Mock implements AudioPlaybackService {}

/// Odchozí strana spojení: pamatuje si, co klient poslal.
class _FakeSink extends Fake implements WebSocketSink {
  final List<String> sent = [];

  @override
  void add(dynamic data) => sent.add(data as String);

  @override
  Future<void> close([int? closeCode, String? closeReason]) async {}
}

/// Spojení se serverem bez sítě: test určuje, co server pošle a kdy spojení zavře.
class _FakeChannel extends Fake implements WebSocketChannel {
  /// S [opens] false se spojení samo neotevře (síť bez odezvy).
  _FakeChannel({bool opens = true}) {
    if (opens) _opened.complete();
  }

  final Completer<void> _opened = Completer<void>();
  final StreamController<dynamic> _incoming = StreamController<dynamic>();
  final _FakeSink _sink = _FakeSink();
  int? _closeCode;
  String? _closeReason;

  @override
  Stream<dynamic> get stream => _incoming.stream;

  @override
  WebSocketSink get sink => _sink;

  @override
  Future<void> get ready => _opened.future;

  @override
  int? get closeCode => _closeCode;

  @override
  String? get closeReason => _closeReason;

  /// Nastavení spojení, které klient poslal jako první zprávu.
  Map<String, dynamic> get setup =>
      (jsonDecode(_sink.sent.first) as Map<String, dynamic>)['setup'] as Map<String, dynamic>;

  void failsToOpen() => _opened.completeError(Exception('Connection timed out'));

  void serverSays(Map<String, dynamic> message) => _incoming.add(jsonEncode(message));

  /// Server (s kódem), nebo síť (bez kódu) zavře spojení.
  void serverCloses([int? code, String? reason]) {
    _closeCode = code;
    _closeReason = reason;
    _incoming.close();
  }
}

void main() {
  late GeminiLiveClient client;

  setUp(() {
    client = GeminiLiveClient('test-key', AudioPlaybackService());
  });

  group('messages from the server', () {
    late _MockPlayback playback;
    late List<String> events;

    setUp(() {
      playback = _MockPlayback();
      when(() => playback.playPcmData(any())).thenAnswer((_) async {});
      when(() => playback.interrupt()).thenAnswer((_) async {});
      events = [];
      client = GeminiLiveClient('test-key', playback)
        ..onInterrupted = (() => events.add('interrupted'))
        ..onUserTranscriptReceived = ((text) => events.add('student: $text'))
        ..onTextReceived = ((text) => events.add('tutor: $text'))
        ..onAudioReceived = (() => events.add('audio'))
        ..onTurnComplete = (() => events.add('turnComplete'))
        ..onError = ((message) => events.add('error: $message'))
        ..onConnectionStatusChanged = ((connected) => events.add('connected: $connected'));
    });

    void server(Object message) => client.handleMessageForTesting(message is String ? message : jsonEncode(message));

    final pcm = base64Encode([1, 2, 3, 4]);
    const expected = [
      'interrupted',
      'student: Hi',
      'tutor: Hello',
      'audio',
      'tutor:  there',
      'turnComplete',
    ];

    test('are handled in a fixed order', () {
      server({
        'serverContent': {
          'turnComplete': true,
          'generationComplete': true,
          'modelTurn': {
            'parts': [
              {'thought': true, 'text': 'The student greets me.'},
              {
                'inlineData': {'mimeType': 'audio/pcm;rate=24000', 'data': pcm}
              },
              {
                'inlineData': {'mimeType': 'image/png', 'data': pcm}
              },
              {'text': ' there'},
            ]
          },
          'outputTranscription': {'text': 'Hello'},
          'inputTranscription': {'text': 'Hi'},
          'interrupted': true,
        },
        'usageMetadata': {'totalTokenCount': 100},
      });

      expect(events, expected);
      verifyInOrder([() => playback.interrupt(), () => playback.playPcmData([1, 2, 3, 4])]);
      verifyNever(() => playback.playPcmData(any()));
    });

    test('may use snake_case names and arrive as bytes', () {
      client.handleMessageForTesting(utf8.encode(jsonEncode({
        'server_content': {
          'turn_complete': true,
          'model_turn': {
            'parts': [
              {
                'inline_data': {'mime_type': 'audio/pcm;rate=24000', 'data': pcm}
              },
              {'text': ' there'},
            ]
          },
          'output_transcription': {'text': 'Hello'},
          'input_transcription': {'text': 'Hi'},
          'interrupted': true,
        },
        'usageMetadata': {'total_token_count': 100},
      })));

      expect(events, expected);
    });

    test('a high token usage does not drop the connection', () {
      // V lekci 46 server hlásil až 100 tisíc tokenů za tah a spojení se obnovilo 19×
      server({
        'serverContent': {'turnComplete': true},
        'usageMetadata': {'totalTokenCount': 100061, 'promptTokenCount': 99000},
      });

      expect(events, ['turnComplete']);
    });

    test('during a pause the tutor is not played', () {
      client.muteOutput = true;
      server({
        'serverContent': {
          'modelTurn': {
            'parts': [
              {
                'inlineData': {'mimeType': 'audio/pcm;rate=24000', 'data': pcm}
              }
            ]
          }
        }
      });

      expect(events, ['audio']);
      verifyNever(() => playback.playPcmData(any()));
    });

    /// Kousek odpovědi tutora: přepis i zvuk.
    void tutorSpeaks(String text) => server({
          'serverContent': {
            'outputTranscription': {'text': text},
            'modelTurn': {
              'parts': [
                {
                  'inlineData': {'mimeType': 'audio/pcm;rate=24000', 'data': pcm}
                }
              ]
            },
          },
        });

    void turnEnds() => server({
          'serverContent': {'turnComplete': true}
        });

    test('a silenced tutor is neither played nor shown until the end of the turn', () {
      client.onSilencedTurnComplete = () => events.add('silenced turnComplete');
      tutorSpeaks('Let me tell you');
      expect(events, ['tutor: Let me tell you', 'audio']);

      // Student klepl na vlnu. Server o tom neví a zbytek odpovědi posílá dál
      client.silenceCurrentTurn();
      events.clear();
      clearInteractions(playback);
      tutorSpeaks(' a long story');
      turnEnds();
      expect(events, ['silenced turnComplete']);
      verifyNever(() => playback.playPcmData(any()));

      // Další odpověď už zní
      tutorSpeaks('Sure');
      turnEnds();
      expect(events, ['silenced turnComplete', 'tutor: Sure', 'audio', 'turnComplete']);
      verify(() => playback.playPcmData(any())).called(1);
    });

    test('a silenced turn interrupted by the student does not mute the next answer', () {
      tutorSpeaks('Let me tell you');
      client.silenceCurrentTurn();
      server({
        'serverContent': {'interrupted': true}
      });
      events.clear();

      tutorSpeaks('Sure');
      expect(events, ['tutor: Sure', 'audio']);
    });

    test('silencing the end of a turn already sent whole does not mute the next answer', () {
      tutorSpeaks('Hello');
      turnEnds();
      // Konec odpovědi ještě hraje, server už ji ale celou poslal
      client.silenceCurrentTurn();
      events.clear();

      tutorSpeaks('Sure');
      turnEnds();
      expect(events, ['tutor: Sure', 'audio', 'turnComplete']);
    });

    test('a broken part does not lose what came before it nor the next messages', () {
      server({
        'serverContent': {
          'inputTranscription': {'text': 'Hi'},
          'modelTurn': {
            'parts': [
              {
                'inlineData': {'mimeType': 'audio/pcm;rate=24000', 'data': '%%%'}
              }
            ]
          },
        },
      });
      server('not json');
      server('[1, 2]');
      client.handleMessageForTesting(42);
      server({
        'serverContent': {'turnComplete': true}
      });

      expect(events, ['student: Hi', 'turnComplete']);
    });

    test('an error is reported and the rest of the message is skipped', () {
      client.attachSinkForTesting((_) {});
      server({
        'error': {'message': 'Internal error'},
        'serverContent': {'turnComplete': true},
      });

      expect(events, ['error: Internal error']);
    });

    test('control tokens are removed from the text, five in a row restart the connection', () {
      void tutorSays(String text) => server({
            'serverContent': {
              'outputTranscription': {'text': text}
            }
          });

      tutorSays('Hello<ctrl46>');
      for (var i = 0; i < 4; i++) {
        tutorSays('<ctrl46>');
      }
      tutorSays('there'); // normální text počítadlo vynuluje
      for (var i = 0; i < 4; i++) {
        tutorSays('<ctrl46>');
      }
      expect(events, ['tutor: Hello', 'tutor: there']);

      tutorSays('<ctrl46>');
      expect(events.last, 'connected: false');
    });

    test('goAway restarts the connection after the rest of the message', () {
      server({
        'goAway': {'timeLeft': '10s'},
        'serverContent': {'turnComplete': true},
      });

      expect(events, ['turnComplete', 'connected: false']);
    });
  });

  group('speech confirmed by the server', () {
    late List<String> sent;

    setUp(() {
      sent = [];
      client.attachSinkForTesting(sent.add);
    });

    /// Druhy odeslaných zpráv realtimeInput (activityStart, audio, activityEnd).
    List<String> sentKinds() => [
          for (final message in sent)
            ((jsonDecode(message) as Map)['realtimeInput'] as Map).keys.single as String,
        ];

    void server(String type) => client.handleMessageForTesting(jsonEncode({
          'voiceActivity': {'type': type},
        }));

    /// Krátká replika („Mhm“) odeslaná celá najednou.
    void shortReply() {
      client.sendActivityStart();
      server('ACTIVITY_START');
      client.sendAudioChunk([1, 2]);
      client.sendActivityEnd();
    }

    test('the next speech waits until the server confirms the end of the previous one', () {
      // Lekce 19: student mluvil dál 0,5 s po krátkém „Mhm“. Server activityStart poslaný
      // před potvrzením konce zahodil i se zvukem a na další řeč už neodpověděl.
      shortReply();
      client.sendActivityStart();
      client.sendAudioChunk([3, 4]);
      expect(sentKinds(), ['activityStart', 'audio', 'activityEnd']);

      server('ACTIVITY_END');
      expect(sentKinds(), ['activityStart', 'audio', 'activityEnd', 'activityStart', 'audio']);

      // Další zvuk už jde rovnou
      client.sendAudioChunk([5, 6]);
      expect(sentKinds().last, 'audio');
      expect(sent, hasLength(6));
    });

    test('a speech already ended while waiting is sent whole and waits for its own confirmation', () {
      shortReply();
      client.sendActivityStart();
      client.sendAudioChunk([3, 4]);
      client.sendActivityEnd();
      client.sendActivityStart();

      server('ACTIVITY_END');
      // Třetí řeč čeká na potvrzení konce druhé
      expect(sentKinds(), ['activityStart', 'audio', 'activityEnd', 'activityStart', 'audio', 'activityEnd']);

      server('ACTIVITY_END');
      expect(sentKinds().last, 'activityStart');
    });

    test('without the server confirming speech the next speech is not delayed', () {
      client.sendActivityStart();
      client.sendActivityEnd();
      client.sendActivityStart();
      expect(sentKinds(), ['activityStart', 'activityEnd', 'activityStart']);
    });

    testWidgets('an end the server never confirms is reported and the held speech is sent', (tester) async {
      var unconfirmed = 0;
      client.onActivityEndUnconfirmed = () => unconfirmed++;
      shortReply();
      client.sendActivityStart();

      await tester.pump(const Duration(milliseconds: 2900));
      expect(unconfirmed, 0);
      expect(sentKinds(), ['activityStart', 'audio', 'activityEnd']);

      await tester.pump(const Duration(milliseconds: 200));
      expect(unconfirmed, 1);
      expect(sentKinds().last, 'activityStart');
    });

    testWidgets('a confirmed end is not reported', (tester) async {
      var unconfirmed = 0;
      client.onActivityEndUnconfirmed = () => unconfirmed++;
      shortReply();
      server('ACTIVITY_END');

      await tester.pump(const Duration(seconds: 5));
      expect(unconfirmed, 0);
    });

    test('a new connection forgets the held speech', () {
      shortReply();
      client.sendActivityStart();
      client.sendAudioChunk([3, 4]);

      client.forceReconnect();
      client.attachSinkForTesting(sent.add);
      server('ACTIVITY_END');
      expect(sentKinds(), ['activityStart', 'audio', 'activityEnd']);
    });
  });

  group('session continuity (trial)', () {
    late List<_FakeChannel> channels;

    /// Kolik prvních spojení se neotevře.
    late int hanging;

    setUp(() {
      channels = [];
      hanging = 0;
      client = GeminiLiveClient('test-key', AudioPlaybackService(), connectChannel: (uri) {
        final channel = _FakeChannel(opens: channels.length >= hanging);
        channels.add(channel);
        return channel;
      });
    });

    /// Test, který na konci zavěsí, aby nezůstaly běžet časovače spojení.
    void testCall(String description, WidgetTesterCallback body) => testWidgets(description, (tester) async {
          await body(tester);
          client.disconnect();
        });

    /// Zahájí lekci a počká, až odejde nastavení spojení.
    Future<void> startLesson(WidgetTester tester) async {
      client.connect(modelName: 'gemini-test-live', systemPrompt: 'You are a tutor.');
      await tester.pump();
    }

    /// Server potvrdí nastavení a pošle token, na který jde navázat.
    Future<void> confirmSetupWithToken(WidgetTester tester, _FakeChannel channel, String token) async {
      channel.serverSays({'setupComplete': {}});
      channel.serverSays({
        'sessionResumptionUpdate': {'newHandle': token, 'resumable': true}
      });
      await tester.pump();
    }

    testCall('without the switch the setup asks for nothing extra', (tester) async {
      await startLesson(tester);

      expect(channels.single.setup, {
        'model': 'models/gemini-test-live',
        'generationConfig': {
          'responseModalities': ['AUDIO'],
          'speechConfig': {
            'voiceConfig': {
              'prebuiltVoiceConfig': {'voiceName': 'Puck'}
            }
          },
        },
        'systemInstruction': {
          'parts': [
            {'text': 'You are a tutor.'}
          ]
        },
        'inputAudioTranscription': <String, dynamic>{},
        'outputAudioTranscription': <String, dynamic>{},
        // Konec řeči hlásí aplikace, ne server
        'realtimeInputConfig': {
          'automaticActivityDetection': {'disabled': true},
          'activityHandling': 'START_OF_ACTIVITY_INTERRUPTS',
          'turnCoverage': 'TURN_INCLUDES_ONLY_ACTIVITY',
        },
      });

      // Token, který server pošle sám od sebe, se nepoužije
      await confirmSetupWithToken(tester, channels.single, 'token-1');
      client.forceReconnect();
      await tester.pump();
      expect(channels.last.setup.keys, isNot(contains('sessionResumption')));
      expect(client.resumedSession, isFalse);
    });

    testCall('with the switch the setup asks for a token and for context compression', (tester) async {
      client.sessionContinuity = true;
      await startLesson(tester);

      final setup = channels.single.setup;
      // Obě pole jsou přímo v setup, ne v generationConfig
      expect(setup['sessionResumption'], <String, dynamic>{});
      expect(setup['contextWindowCompression'], {
        'slidingWindow': {'targetTokens': LiveSessionContinuity.compressionTargetTokens},
        'triggerTokens': LiveSessionContinuity.compressionTriggerTokens,
      });
      expect((setup['generationConfig'] as Map).keys, isNot(contains('contextWindowCompression')));
      expect(client.resumedSession, isFalse);
    });

    testCall('a new connection resumes with the last token the server marked as resumable', (tester) async {
      client.sessionContinuity = true;
      await startLesson(tester);
      await confirmSetupWithToken(tester, channels.single, 'token-1');
      // Model zrovna mluví: na tento okamžik navázat nejde, platí předchozí token
      channels.single.serverSays({
        'sessionResumptionUpdate': {'newHandle': '', 'resumable': false}
      });
      await tester.pump();

      client.forceReconnect();
      await tester.pump();

      expect(channels, hasLength(2));
      expect(channels.last.setup['sessionResumption'], {'handle': 'token-1'});
      expect(client.resumedSession, isTrue);
    });

    testCall('a network drop keeps the token for the next attempt', (tester) async {
      client.sessionContinuity = true;
      await startLesson(tester);
      await confirmSetupWithToken(tester, channels.single, 'token-1');

      // Spojení spadlo bez kódu od serveru (síť)
      channels.single.serverCloses();
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));

      expect(channels, hasLength(2));
      expect(channels.last.setup['sessionResumption'], {'handle': 'token-1'});
    });

    testCall('forgetting the session makes the next connection start fresh', (tester) async {
      client.sessionContinuity = true;
      await startLesson(tester);
      await confirmSetupWithToken(tester, channels.single, 'token-1');

      // Agent to volá, když model neodpovídá nebo je kontext moc velký
      client.forgetSession();
      client.forceReconnect();
      await tester.pump();

      expect(channels.last.setup['sessionResumption'], <String, dynamic>{});
      expect(client.resumedSession, isFalse);
    });

    testCall('a new lesson does not resume the previous one', (tester) async {
      client.sessionContinuity = true;
      await startLesson(tester);
      await confirmSetupWithToken(tester, channels.single, 'token-1');
      client.disconnect();

      await startLesson(tester);

      expect(channels.last.setup['sessionResumption'], <String, dynamic>{});
    });

    testCall('a token the server refuses is dropped and the next attempt goes without it', (tester) async {
      // S dřívějším modelem končilo navázání tokenem smyčkou zavření 1007
      client.sessionContinuity = true;
      await startLesson(tester);
      await confirmSetupWithToken(tester, channels.single, 'token-1');
      client.forceReconnect();
      await tester.pump();
      expect(channels.last.setup['sessionResumption'], {'handle': 'token-1'});

      channels.last.serverCloses(1007, 'Invalid session handle');
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));

      expect(channels, hasLength(3));
      // Žádost o token i komprese zůstávají, jen se nenavazuje
      expect(channels.last.setup['sessionResumption'], <String, dynamic>{});
      expect(channels.last.setup.keys, contains('contextWindowCompression'));
      expect(client.resumedSession, isFalse);
    });

    testCall('when the server still holds the old connection, the next one goes without the token at once',
        (tester) async {
      // Lekce 33: po výpadku Wi-Fi server mrtvé spojení držel ještě 18 s a čtyři
      // opakování s tokenem jen prodloužila ticho
      client.sessionContinuity = true;
      await startLesson(tester);
      await confirmSetupWithToken(tester, channels.single, 'token-1');
      channels.single.serverCloses();
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(channels, hasLength(2));
      expect(channels.last.setup['sessionResumption'], {'handle': 'token-1'});

      channels.last.serverCloses(1008, 'BidiGenerateContent session is already connected to an existing client');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Bez dvouvteřinové prodlevy mezi pokusy, hovor dostane shrnutí
      expect(channels, hasLength(3));
      expect(channels.last.setup['sessionResumption'], <String, dynamic>{});
      channels.last.serverSays({'setupComplete': {}});
      await tester.pump();
      expect(client.resumedSession, isFalse);
      expect(client.isConnected, isTrue);
    });

    testCall('a refused setup first drops the compression, then the token request', (tester) async {
      client.sessionContinuity = true;
      await startLesson(tester);

      channels.last.serverCloses(1007, 'Unknown name "contextWindowCompression"');
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(channels, hasLength(2));
      expect(channels.last.setup['sessionResumption'], <String, dynamic>{});
      expect(channels.last.setup.keys, isNot(contains('contextWindowCompression')));

      channels.last.serverCloses(1007, 'Unknown name "sessionResumption"');
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));
      // Lekce běží dál jako bez souvislého hovoru
      expect(channels, hasLength(3));
      expect(channels.last.setup.keys, isNot(contains('sessionResumption')));
      expect(channels.last.setup.keys, isNot(contains('contextWindowCompression')));
    });

    testCall('an overloaded server is not taken for a refused setup', (tester) async {
      // Lekce 43: kvůli přetížení hovor přišel o zkracování kontextu, i když ho server umí
      client.sessionContinuity = true;
      await startLesson(tester);

      channels.last.serverCloses(1011, 'This model is currently experiencing high demand. Please try again later.');
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));

      expect(channels, hasLength(2));
      expect(channels.last.setup.keys, containsAll(['sessionResumption', 'contextWindowCompression']));
    });

    testCall('an error message before the setup is confirmed does not end the lesson', (tester) async {
      final errors = <String>[];
      client.onError = errors.add;
      client.sessionContinuity = true;
      await startLesson(tester);

      channels.last.serverSays({
        'error': {'message': 'contextWindowCompression is not supported'}
      });
      await tester.pump();

      expect(errors, isEmpty);
      expect(channels, hasLength(2));
      expect(channels.last.setup.keys, isNot(contains('contextWindowCompression')));
    });

    testCall('text and audio are sent in the format of the Live API', (tester) async {
      await startLesson(tester);
      channels.single.serverSays({'setupComplete': {}});
      await tester.pump();

      client.sendText('Hello');
      client.sendClientContent(role: 'user', text: 'Context');
      client.sendAudioChunk([1, 2, 3, 4]);

      Map<String, dynamic> content(String text, {required bool turnComplete}) => {
            'clientContent': {
              'turns': [
                {
                  'role': 'user',
                  'parts': [
                    {'text': text}
                  ]
                }
              ],
              'turnComplete': turnComplete,
            }
          };
      expect(channels.single._sink.sent.skip(1).map(jsonDecode), [
        content('Hello', turnComplete: true),
        content('Context', turnComplete: false),
        {
          'realtimeInput': {
            'audio': {'mimeType': 'audio/pcm;rate=16000', 'data': 'AQIDBA=='}
          }
        },
      ]);
    });

    testCall('a lost connection is tried again five times, then the lesson learns about it', (tester) async {
      final errors = <String>[];
      client.onError = errors.add;
      await startLesson(tester);

      for (var attempt = 1; attempt <= 5; attempt++) {
        channels.last.serverCloses();
        await tester.pump();
        // Prodlevy 2, 4, 6, 8 a 10 s
        await tester.pump(Duration(seconds: attempt * 2 - 1));
        expect(channels, hasLength(attempt));
        await tester.pump(const Duration(seconds: 1));
        expect(channels, hasLength(attempt + 1));
      }
      expect(errors, isEmpty);
      expect(channels.last.setup, channels.first.setup);

      channels.last.serverCloses();
      await tester.pump();
      expect(errors, ['Nepodařilo se obnovit spojení po 5 pokusech.']);
    });

    testCall('after all the attempts failed a forced reconnect still resumes the conversation', (tester) async {
      client.sessionContinuity = true;
      await startLesson(tester);
      await confirmSetupWithToken(tester, channels.single, 'token-1');

      // Aplikace je na pozadí bez sítě, klient to vzdá
      for (var failed = 0; failed <= 5; failed++) {
        channels.last.serverCloses();
        await tester.pump();
        await tester.pump(const Duration(seconds: 10));
      }
      expect(channels, hasLength(6));
      expect(client.isConnected, isFalse);

      // Student se vrátil do aplikace
      client.forceReconnect();
      await tester.pump();
      expect(channels, hasLength(7));
      expect(channels.last.setup['sessionResumption'], {'handle': 'token-1'});
    });

    testCall('a connection that does not open in ten seconds is replaced by a new one', (tester) async {
      hanging = 1;
      final statuses = <bool>[];
      client.onConnectionStatusChanged = statuses.add;
      await startLesson(tester);

      await tester.pump(const Duration(seconds: 9));
      expect(statuses, isEmpty);
      await tester.pump(const Duration(seconds: 1));
      expect(statuses, [false]);
      await tester.pump(const Duration(seconds: 2));
      expect(channels, hasLength(2));
      channels.last.serverSays({'setupComplete': {}});
      await tester.pump();
      expect(client.isConnected, isTrue);

      // Opuštěné spojení ohlásí chybu, až když nové běží. Dřív by ho tím nahradilo dalším
      channels.first.failsToOpen();
      await tester.pump(const Duration(seconds: 30));
      expect(channels, hasLength(2));
      expect(client.isConnected, isTrue);
    });

    testCall('an open connection with a setup the server never confirms is replaced too', (tester) async {
      await startLesson(tester);
      expect(channels.single.setup, isNotEmpty);

      await tester.pump(const Duration(seconds: 12));
      expect(channels, hasLength(2));
      expect(channels.last.setup, channels.first.setup);
    });

    testCall('when no connection opens, the lesson learns about it in a minute and a half', (tester) async {
      hanging = 6;
      final errors = <String>[];
      client.onError = errors.add;
      await startLesson(tester);

      // Šest spojení po 10 s a mezi nimi prodlevy 2, 4, 6, 8 a 10 s
      await tester.pump(const Duration(seconds: 89));
      expect(channels, hasLength(6));
      expect(errors, isEmpty);
      await tester.pump(const Duration(seconds: 1));
      expect(errors, ['Nepodařilo se obnovit spojení po 5 pokusech.']);
    });

    testCall('a silenced turn the server never ends does not mute the answer to something new', (tester) async {
      final heard = <String>[];
      client.onTextReceived = heard.add;
      await startLesson(tester);
      channels.single.serverSays({'setupComplete': {}});

      Future<void> tutorSays(String text) async {
        channels.single.serverSays({
          'serverContent': {
            'outputTranscription': {'text': text}
          }
        });
        await tester.pump();
      }

      final somethingNew = <String, void Function()>{
        'řeč studenta': () => client.sendActivityEnd(),
        'napsaný text': () => client.sendText('Hello'),
        'změna tématu': () => client.sendClientContent(role: 'user', text: 'New topic', turnComplete: true),
      };
      for (final MapEntry(key: name, value: send) in somethingNew.entries) {
        heard.clear();
        await tutorSays('A long story');
        client.silenceCurrentTurn();
        // Skrytý pokyn odpověď nevyvolá, tutor zůstává ztišený
        client.sendClientContent(role: 'user', text: 'Hidden note');
        await tutorSays(' and the rest of it');
        send();
        await tutorSays('Sure');
        expect(heard, ['A long story', 'Sure'], reason: name);
      }
    });

    testCall('the confirmed setup is announced', (tester) async {
      var announced = 0;
      client.onSetupComplete = () => announced++;
      await startLesson(tester);
      expect(client.isConnected, isFalse);

      channels.single.serverSays({'setupComplete': {}});
      await tester.pump();

      expect(announced, 1);
      expect(client.isConnected, isTrue);
    });
  });

  test('a forced reconnect reports the drop', () {
    final statuses = <bool>[];
    client.onConnectionStatusChanged = statuses.add;

    client.forceReconnect();

    // Agent se o výpadku dozví a po připojení obnoví kontext hovoru
    expect(statuses, [false]);
  });
}
