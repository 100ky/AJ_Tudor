import 'package:flutter_test/flutter_test.dart';
import 'package:aj_tudor/services/gemini/live_protocol.dart';

/// Událost jako text, ať se v testu dají porovnat celé řady.
String _describe(LiveServerEvent event) => switch (event) {
      LiveSignal() => event.name,
      LiveVoiceActivity(:final data) => 'voiceActivity $data',
      LiveServerError(:final message) => 'error $message',
      LiveTokenUsage(:final total) => 'tokens $total',
      LiveStudentTranscript(:final text) => 'student $text',
      LiveStudentInterim(:final text) => 'guess $text',
      LiveTutorTranscript(:final text) => 'tutor $text',
      LiveTutorText(:final text) => 'text $text',
      LiveTutorAudio(:final pcm) => 'audio $pcm',
      LiveSessionResumption(:final data) => 'resumption $data',
    };

void main() {
  List<String> parse(Map<String, dynamic> message) => parseLiveServerMessage(message).map(_describe).toList();

  group('parseLiveServerMessage', () {
    test('gives the events in the order the call needs, whatever the order in the message', () {
      final events = parse({
        'goAway': {'timeLeft': '10s'},
        'sessionResumptionUpdate': {'resumable': false},
        'serverContent': {
          'generationComplete': true,
          'turnComplete': true,
          'modelTurn': {
            'parts': [
              {'text': 'Hi'}
            ]
          },
          'outputTranscription': {'text': 'Hello'},
          'inputTranscription': {'text': 'Good morning'},
          'interrupted': true,
        },
        'usageMetadata': {'totalTokenCount': 100},
        'setupComplete': <String, dynamic>{},
        'voiceActivity': {'type': 'ACTIVITY_END'},
      });

      expect(events, [
        'voiceActivity {type: ACTIVITY_END}',
        'setupComplete',
        'tokens 100',
        'interrupted',
        'student Good morning',
        'tutor Hello',
        'text Hi',
        'turnComplete',
        'generationComplete',
        'resumption {resumable: false}',
        // Až nakonec, spojení se po něm obnovuje
        'goAway',
      ]);
    });

    test('accepts snake_case names', () {
      expect(
        parse({
          'voice_activity': {'type': 'ACTIVITY_START'},
          'setup_complete': <String, dynamic>{},
          'usage_metadata': {'total_token_count': '42'},
          'server_content': {
            'input_transcription': {'text': 'Hi'},
            'model_turn': {
              'parts': [
                {
                  'inline_data': {'mime_type': 'audio/pcm;rate=24000', 'data': 'AQI='}
                }
              ]
            },
            'turn_complete': true,
          },
          'go_away': <String, dynamic>{},
        }),
        [
          'voiceActivity {type: ACTIVITY_START}',
          'setupComplete',
          'tokens 42',
          'student Hi',
          'audio [1, 2]',
          'turnComplete',
          'goAway',
        ],
      );
    });

    test('an error ends the message, even without a description', () {
      expect(
        parse({
          'error': {'message': 'Internal error'},
          'serverContent': {'turnComplete': true},
        }),
        ['error Internal error'],
      );
      expect(parse({'error': 'boom'}), ['error boom']);
      expect(parse({'error': null}), ['error Neznámá chyba serveru']);
    });

    test('tells the guess of what the student is saying from the final transcript', () {
      expect(
        parse({
          'serverContent': {
            'inputTranscription': {'text': 'I was at home.'},
            'interimInputTranscription': {'text': 'I was at'},
          }
        }),
        ['guess I was at', 'student I was at home.'],
      );
    });

    test('skips what the call has no use for', () {
      expect(
        parse({
          'usageMetadata': {'totalTokenCount': 0},
          'serverContent': {
            'interrupted': false,
            'turnComplete': false,
            'inputTranscription': <String, dynamic>{},
            'modelTurn': {
              'parts': [
                {'thought': true, 'text': 'The student greets me.'},
                {
                  'inlineData': {'mimeType': 'image/png', 'data': 'AQI='}
                },
                {'functionCall': <String, dynamic>{}},
              ]
            },
          },
          'somethingNew': true,
        }),
        isEmpty,
      );
    });

    test('a broken part throws only after the events before it were handed over', () {
      final seen = <String>[];
      expect(
        () => parseLiveServerMessage({
          'serverContent': {
            'inputTranscription': {'text': 'Hi'},
            'modelTurn': {
              'parts': [
                {
                  'inlineData': {'mimeType': 'audio/pcm', 'data': '%%%'}
                }
              ]
            },
          },
        }).map(_describe).forEach(seen.add),
        throwsFormatException,
      );
      expect(seen, ['student Hi']);
    });
  });

  test('liveSetupMessage adds the models/ prefix once and puts extra fields right into setup', () {
    Map<String, dynamic> setup(String modelName) => liveSetupMessage(
          modelName: modelName,
          systemPrompt: 'You are a tutor.',
          voiceName: 'Puck',
          extraFields: {'sessionResumption': <String, dynamic>{}},
        )['setup'] as Map<String, dynamic>;

    expect(setup('test-live')['model'], 'models/test-live');
    expect(setup('models/test-live')['model'], 'models/test-live');
    expect(setup('test-live')['sessionResumption'], isEmpty);
  });
}
