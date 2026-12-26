import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:aj_tudor/services/gemini/live_caption_client.dart';

/// Odchozí strana spojení: pamatuje si, co klient poslal.
class _FakeSink extends Fake implements WebSocketSink {
  final List<Map<String, dynamic>> sent = [];

  @override
  void add(dynamic data) => sent.add(jsonDecode(data as String) as Map<String, dynamic>);

  @override
  Future<void> close([int? closeCode, String? closeReason]) async {}
}

/// Spojení se serverem bez sítě: test určuje, co server pošle a kdy spojení zavře.
class _FakeChannel extends Fake implements WebSocketChannel {
  final Completer<void> _opened = Completer<void>();
  final StreamController<dynamic> _incoming = StreamController<dynamic>(sync: true);
  final _FakeSink _sink = _FakeSink();

  @override
  Stream<dynamic> get stream => _incoming.stream;

  @override
  WebSocketSink get sink => _sink;

  @override
  Future<void> get ready => _opened.future;

  @override
  int? get closeCode => 1008;

  @override
  String? get closeReason => null;

  void opens() => _opened.complete();

  void failsToOpen() => _opened.completeError(Exception('Connection timed out'));

  void says(Map<String, dynamic> message) => _incoming.add(jsonEncode(message));

  void guesses(String text) => says({
        'serverContent': {
          'interimInputTranscription': {'text': text}
        }
      });

  void settles(String text) => says({
        'serverContent': {
          'inputTranscription': {'text': text}
        }
      });

  void confirms(String activity) => says({
        'voiceActivity': {'type': activity}
      });

  void closes() => _incoming.close();

  /// Co klient poslal po nastavení: začátek a konec řeči a bloky zvuku.
  List<String> get speech => [
        for (final message in _sink.sent)
          if (message['realtimeInput'] case final Map<String, dynamic> input)
            input.containsKey('audio')
                ? 'zvuk ${base64Decode((input['audio'] as Map)['data'] as String).join(',')}'
                : input.keys.single,
      ];
}

void main() {
  late List<_FakeChannel> channels;
  late LiveCaptionClient client;
  late List<String> shown;

  setUp(() {
    channels = [];
    shown = [];
    client = LiveCaptionClient('test-key', connectChannel: (uri) {
      channels.add(_FakeChannel());
      return channels.last;
    })
      ..onChanged = (caption) => shown.add(caption.text);
    addTearDown(client.disconnect);
  });

  /// Server otevře poslední spojení a potvrdí jeho nastavení.
  Future<_FakeChannel> becomesReady(WidgetTester tester) async {
    channels.last.opens();
    await tester.pump();
    channels.last.says({'setupComplete': <String, dynamic>{}});
    return channels.last;
  }

  testWidgets('sends the same speech events as the call and asks for Czech and English', (tester) async {
    client.connect();
    final server = await becomesReady(tester);

    final setup = server._sink.sent.single['setup'] as Map<String, dynamic>;
    expect((setup['inputAudioTranscription'] as Map)['languageCodes'], ['en-US', 'cs-CZ']);
    expect((setup['realtimeInputConfig'] as Map)['automaticActivityDetection'], {'disabled': true});

    client.addAudio([9]); // mimo repliku se nic neposílá
    client.start();
    client.addAudio([1]);
    client.addAudio([2]);
    client.end();
    client.addAudio([9]);
    expect(server.speech, ['activityStart', 'zvuk 1', 'zvuk 2', 'activityEnd']);
  });

  testWidgets('each guess replaces the previous one, the final text replaces the guess', (tester) async {
    client.connect();
    final server = await becomesReady(tester);

    final caption = client.start();
    client.addAudio([1]);
    server.guesses('I like');
    server.guesses('I like playing computer');
    server.guesses('I like playing computer'); // beze změny se nic nehlásí
    client.end();
    server.settles('I like playing computer games.');

    expect(shown, ['I like', 'I like playing computer', 'I like playing computer games.']);
    expect(caption.text, 'I like playing computer games.');
  });

  testWidgets('a long reply settled in pieces keeps all of them', (tester) async {
    client.connect();
    final server = await becomesReady(tester);

    final caption = client.start();
    client.addAudio([1]);
    server.guesses('I was in Brno');
    server.settles('I was in Brno.');
    server.guesses(' A jak se řekne');
    expect(caption.text, 'I was in Brno. A jak se řekne');

    server.settles(' A jak se řekne tchyně?');
    expect(caption.text, 'I was in Brno. A jak se řekne tchyně?');
  });

  testWidgets('hesitation sounds do not make the line jump', (tester) async {
    client.connect();
    final server = await becomesReady(tester);

    final caption = client.start();
    client.addAudio([1]);
    // Skutečné pořadí ze zkoušky 26. 12.: model „Um“ střídavě psal a vynechával
    for (final guess in ['Um, I', 'Um, I like', 'I like playing', 'Um, I like playing']) {
      server.guesses(guess);
    }
    expect(shown, ['I', 'I like', 'I like playing']);

    server.guesses('Um, yesterday I was, uh, at home. Uh-huh, hmm');
    expect(caption.text, 'Yesterday I was, at home. Uh-huh,');
  });

  testWidgets('speech from before the connection is ready is sent once it is', (tester) async {
    final caption = client.start();
    client.addAudio([1]);
    client.addAudio([2]);
    expect(channels, hasLength(1));

    final server = await becomesReady(tester);
    client.addAudio([3]);
    expect(server.speech, ['activityStart', 'zvuk 1', 'zvuk 2', 'zvuk 3']);

    server.guesses('Yesterday I');
    expect(caption.text, 'Yesterday I');
  });

  testWidgets('a late final text belongs to its own reply, not to the next one', (tester) async {
    client.connect();
    final server = await becomesReady(tester);

    final first = client.start();
    client.addAudio([1]);
    server.confirms('ACTIVITY_START');
    server.guesses('Yes');
    client.end();

    // Student začal další repliku dřív, než server potvrdil konec předchozí. Takový začátek
    // by server zahodil i se zvukem, proto počká.
    final second = client.start();
    client.addAudio([2]);
    expect(server.speech, ['activityStart', 'zvuk 1', 'activityEnd']);

    server.settles('Yes, I do.');
    server.confirms('ACTIVITY_END');
    expect(server.speech.skip(3), ['activityStart', 'zvuk 2']);

    server.guesses('And you');
    expect(first.text, 'Yes, I do.');
    expect(second.text, 'And you');
  });

  testWidgets('a connection closed in the middle of a reply keeps the text and continues in a new one',
      (tester) async {
    client.connect();
    final old = await becomesReady(tester);
    final caption = client.start();
    client.addAudio([1]);
    old.guesses('I like playing');

    old.closes(); // limit 10 minut, nebo dlouhá pauza uprostřed řeči
    await tester.pump();
    expect(caption.text, 'I like playing');
    expect(channels, hasLength(1), reason: 'nové spojení se naváže, až když student zase mluví');

    client.addAudio([2]);
    expect(channels, hasLength(2));
    final server = await becomesReady(tester);
    expect(server.speech, ['activityStart', 'zvuk 2']);
    server.guesses('computer games');
    expect(caption.text, 'I like playing computer games');
  });

  testWidgets('a connection the server closed between replies is not a failure', (tester) async {
    for (var i = 0; i < 5; i++) {
      final caption = client.start();
      client.addAudio([1]);
      final server = await becomesReady(tester);
      server.guesses('Reply $i');
      expect(caption.text, 'Reply $i');
      client.end();
      server.closes();
      await tester.pump();
    }
    expect(channels, hasLength(5));
  });

  testWidgets('gives up after three failures in a row and tries again in the next call', (tester) async {
    client.start();
    client.addAudio([1]);
    channels.last.failsToOpen();
    await tester.pump();
    client.addAudio([1]); // první nezdar se zkusí hned znovu
    expect(channels, hasLength(2));

    await tester.pump(const Duration(seconds: 5)); // server nastavení nepotvrdil
    client.addAudio([1]); // po druhém se chvíli počká
    expect(channels, hasLength(2));
    await tester.pump(const Duration(seconds: 2));
    client.addAudio([1]);
    expect(channels, hasLength(3));

    channels.last.says({
      'error': {'message': 'Quota exceeded'}
    });
    await tester.pump(const Duration(seconds: 30));
    client.addAudio([1]);
    client.start();
    client.addAudio([1]);
    expect(channels, hasLength(3));

    client.disconnect();
    client.connect();
    expect(channels, hasLength(4));
    client.disconnect();
  });

  testWidgets('the end of the call leaves no timer and no connection behind', (tester) async {
    final caption = client.start();
    client.addAudio([1]);
    client.disconnect();
    // Spojení, které se otevřelo až po konci hovoru, už nic neposílá
    channels.last.opens();
    await tester.pump();
    expect(channels.last._sink.sent, isEmpty);
    expect(caption.text, isEmpty);
  });
}
