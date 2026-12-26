import 'package:flutter_test/flutter_test.dart';
import 'package:aj_tudor/services/agents/voice_tutor/student_utterance.dart';
import 'package:aj_tudor/services/gemini/live_caption_client.dart';

/// Úsek průběžného přepisu s daným textem.
class _Caption extends LiveCaption {
  _Caption(this.text);

  @override
  final String text;
}

void main() {
  group('StudentUtterance', () {
    test('the corrected transcript wins over the live one once it is done', () {
      final utterance = StudentUtterance(sessionId: 1)..liveText = '¿Qué?';
      expect(utterance.finalText, '¿Qué?');

      utterance
        ..correctedText = 'Cože?'
        ..correctionDone = true;
      expect(utterance.finalText, 'Cože?');
    });

    test('a failed correction falls back to the live transcript', () {
      final failed = StudentUtterance(sessionId: 1)
        ..liveText = 'I need practice.'
        ..correctionDone = true;

      expect(failed.finalText, 'I need practice.');
    });

    test('no speech in the recording drops a short live guess but keeps a longer one', () {
      final noise = StudentUtterance(sessionId: 1)
        ..liveText = '¿Qué?'
        ..correctedText = ''
        ..correctionDone = true;
      final missed = StudentUtterance(sessionId: 1)
        ..liveText = 'I need more practice.'
        ..correctedText = ''
        ..correctionDone = true;

      expect(noise.finalText, '');
      expect(missed.finalText, 'I need more practice.');
    });

    test('a correction cut down to one word of a long recording loses to the live transcript', () {
      // Lekce 39: flash-lite z 12 s zvuku vrátil jen „he“ a nahradil jím celou větu
      StudentUtterance long(String corrected) => StudentUtterance(sessionId: 1)
        ..addAudio(List.filled(12 * 32000, 0))
        ..liveText = 'He will help us with redesign Power BI reports.'
        ..correctedText = corrected
        ..correctionDone = true;
      final short = StudentUtterance(sessionId: 1)
        ..addAudio(List.filled(2 * 32000, 0))
        ..liveText = 'Yes, I do.'
        ..correctedText = 'Yes.'
        ..correctionDone = true;

      expect(long('he').finalText, 'He will help us with redesign Power BI reports.');
      expect(long('He will help us with redesigning Power BI reports.').finalText,
          'He will help us with redesigning Power BI reports.');
      expect(short.finalText, 'Yes.');
    });

    test('shows the captions right away and a short live guess only once the correction confirms it', () {
      final guess = StudentUtterance(sessionId: 1)..liveText = '¿Qué?';
      final captioned = StudentUtterance(sessionId: 1)
        ..captions.add(_Caption('Yes.'))
        ..liveText = 'Jez.';
      final longer = StudentUtterance(sessionId: 1)..liveText = 'I need practice.';

      expect(guess.shownText, '');
      expect(captioned.shownText, 'Yes.');
      expect(longer.shownText, 'I need practice.');

      guess
        ..correctedText = 'Cože?'
        ..correctionDone = true;
      expect(guess.shownText, 'Cože?');
    });

    test('words the student has already seen survive a correction that heard nothing', () {
      final utterance = StudentUtterance(sessionId: 1)
        ..captions.add(_Caption('No.'))
        ..correctedText = ''
        ..correctionDone = true;

      expect(utterance.finalText, 'No.');
    });

    test('the captions stand in for a failed correction before the live transcript', () {
      final utterance = StudentUtterance(sessionId: 1)
        ..captions.addAll([_Caption('A jak se řekne'), _Caption('tchyně?')])
        ..liveText = 'Aja xeretne teña?'
        ..correctionDone = true;

      expect(utterance.finalText, 'A jak se řekne tchyně?');
    });

    test('reopening keeps the text the student has seen and adds the new speech behind it', () {
      final utterance = StudentUtterance(sessionId: 1)
        ..captions.add(_Caption('I was in Brno'))
        ..liveText = 'I was in Brno.'
        ..correctedText = 'I was in Brno yesterday.'
        ..correctionDone = true;

      utterance.reopen();
      expect(utterance.shownText, 'I was in Brno yesterday.');

      utterance.captions.add(_Caption('And we cooked.'));
      expect(utterance.shownText, 'I was in Brno yesterday. And we cooked.');

      // Oprava celého zvuku selže: nic z repliky se neztratí
      utterance.correctionDone = true;
      expect(utterance.finalText, 'I was in Brno yesterday. And we cooked.');
    });

    test('reopening keeps a short guess nobody has seen yet hidden, but not forgotten', () {
      final utterance = StudentUtterance(sessionId: 1)..liveText = 'Well,';

      utterance.reopen();
      expect(utterance.shownText, '');

      utterance.liveText += ' I think so.';
      expect(utterance.shownText, 'Well, I think so.');
    });

    test('is ready to save only with both transcripts and only once', () {
      final utterance = StudentUtterance(sessionId: 1);
      expect(utterance.readyToSave, isFalse);

      utterance.correctionDone = true;
      expect(utterance.readyToSave, isFalse);

      utterance.liveDone = true;
      expect(utterance.readyToSave, isTrue);

      utterance.saved = true;
      expect(utterance.readyToSave, isFalse);
    });

    test('reopening keeps the audio and invalidates the running correction', () {
      final utterance = StudentUtterance(sessionId: 1)..addAudio([1, 2]);
      final round = utterance.beginCorrection();
      utterance
        ..correctedText = 'old'
        ..correctionDone = true;

      utterance.reopen();
      utterance.addAudio([3, 4]);

      expect(utterance.isCurrentRound(round), isFalse);
      expect(utterance.correctionDone, isFalse);
      expect(utterance.correctedText, isNull);
      expect(utterance.audioBytes(), [1, 2, 3, 4]);
    });

    test('audio over two minutes is not sent for correction', () {
      final utterance = StudentUtterance(sessionId: 1)
        ..addAudio(List<int>.filled(StudentUtterance.maxAudioBytes, 0))
        ..addAudio([1]);

      expect(utterance.audioBytes(), isEmpty);
    });
  });
}
