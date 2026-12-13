import 'package:aj_tudor/services/agents/voice_tutor/background_sound_gate.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const student = 0.30;
  const silence = 0.03;

  late BackgroundSoundGate gate;

  setUp(() => gate = BackgroundSoundGate(audibleLevel: 0.058));

  /// Zvuk o hlasitosti [volume] po dobu [ms] v blocích po 80 ms.
  void hear(double volume, int ms) {
    for (var i = 0; i < ms ~/ 80; i++) {
      gate.add(volume, 80);
    }
  }

  test('a quieter sound that goes on after the student raises the threshold just above it', () {
    hear(student, 4000);
    expect(gate.backgroundLevel, isNull);

    hear(0.12, 2400);

    expect(gate.studentLevel, student);
    expect(gate.backgroundLevel, 0.12);
    expect(gate.holdThreshold, inExclusiveRange(0.12, gate.startThreshold));
    // I o dost tišší student než na začátku hovoru pořád projde
    expect(gate.startThreshold, lessThan(0.16));
  });

  test('in a quiet room nothing changes, even when the student speaks much more quietly', () {
    hear(student, 4000);
    hear(silence, 2400);
    // O 12 dB tišší věta s jedním hlasitějším slovem a pauzou
    hear(0.15, 2400);
    hear(0.19, 80);
    hear(0.15, 2400);
    hear(silence, 800);
    hear(0.15, 4000);

    expect(gate.backgroundLevel, isNull);
    expect(gate.startThreshold, 0);
  });

  test('pauses between words are not taken for a background sound', () {
    for (var i = 0; i < 20; i++) {
      hear(student, 400);
      hear(0.10, 320);
    }
    expect(gate.backgroundLevel, isNull);
  });

  test('short breaks of a radio speaker do not end the background, switching it off does', () {
    hear(student, 4000);
    for (var i = 0; i < 5; i++) {
      hear(0.12, 1600);
      hear(silence, 640);
    }
    expect(gate.backgroundLevel, 0.12);

    hear(silence, 2400);
    expect(gate.backgroundLevel, isNull);
    expect(gate.startThreshold, 0);
  });

  test('a sound almost as loud as the student cannot be told apart', () {
    hear(student, 4000);
    hear(0.22, 6000);
    expect(gate.backgroundLevel, isNull);
  });

  test('a short bang does not make the student look quiet', () {
    hear(student, 4000);
    hear(0.70, 400);
    hear(student, 2000);

    expect(gate.studentLevel, student);
    expect(gate.backgroundLevel, isNull);
  });

  test('after half a minute without a louder voice the student may be the quieter one', () {
    hear(student, 4000);
    hear(0.12, 34000);

    expect(gate.studentLevel, 0.12);
    expect(gate.startThreshold, lessThan(0.12));
  });

  test('levels for the log come once per ten seconds', () {
    hear(student, 9600);
    expect(gate.takeReport(), isNull);
    hear(student, 800);
    expect(gate.takeReport(), contains('student 0.300, pozadí –'));
    expect(gate.takeReport(), isNull);
  });

  test('a new lesson starts from scratch', () {
    hear(student, 4000);
    hear(0.12, 2400);
    final fresh = BackgroundSoundGate(audibleLevel: 0.058);
    gate.reset();

    expect(gate.studentLevel, fresh.studentLevel);
    expect(gate.backgroundLevel, isNull);
    expect(gate.startThreshold, fresh.startThreshold);
  });

  group('start of the call, before the student spoke', () {
    test('a radio heard from the first second is not taken for the student', () {
      // Lekce 44: rádio na 0,045 až 0,089 otevřelo řeč studenta ještě před úvodem tutora
      for (var i = 0; i < 12; i++) {
        hear(0.089, 160);
        expect(gate.startThreshold, greaterThan(0.089));
        hear(0.05, 80);
        expect(gate.holdThreshold, greaterThan(0.089));
      }

      expect(gate.backgroundLevel, 0.089);
      expect(gate.startThreshold, lessThan(0.12));
    });

    test('a quiet room is recognised before the tutor finishes the opening line', () {
      expect(gate.startThreshold, greaterThan(0.1));
      hear(silence, 1360);
      expect(gate.startThreshold, 0);

      // Potichu mluvící student se pozná jako dřív
      hear(0.09, 6000);
      expect(gate.startThreshold, 0);
    });

    test('a student who speaks first is heard, after four seconds even a quiet one', () {
      expect(gate.startThreshold, lessThan(0.12));

      for (var i = 0; i < 14; i++) {
        hear(0.09, 80);
        hear(silence, 240);
      }
      expect(gate.backgroundLevel, isNull);
      expect(gate.startThreshold, 0);
    });

    test('the usual loudness gives way to the real one', () {
      hear(0.15, 31000);
      expect(gate.studentLevel, 0.15);

      hear(student, 1040);
      expect(gate.studentLevel, student);
    });
  });
}
