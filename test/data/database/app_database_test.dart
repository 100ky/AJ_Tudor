import 'dart:io';

import 'package:drift/native.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:aj_tudor/data/database/app_database.dart';

/// Tabulky z první verze aplikace (červenec 2026, schéma 1): bez kartiček, příznaků
/// `in_flashcard`, odhadu úrovně, faktů o studentovi a připraveného tématu.
const _firstSchema = '''
  CREATE TABLE "sessions" (
    "id" INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
    "started_at" INTEGER NOT NULL,
    "ended_at" INTEGER NULL,
    "fluency_score" REAL NULL,
    "total_user_utterances" INTEGER NOT NULL DEFAULT 0,
    "total_errors" INTEGER NOT NULL DEFAULT 0,
    "topic_summary" TEXT NULL
  );
  CREATE TABLE "transcripts" (
    "id" INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
    "session_id" INTEGER NOT NULL REFERENCES sessions (id),
    "speaker" TEXT NOT NULL,
    "content" TEXT NOT NULL,
    "timestamp" INTEGER NOT NULL,
    "corrected_form" TEXT NULL
  );
  CREATE TABLE "user_profiles" (
    "id" INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
    "display_name" TEXT NOT NULL DEFAULT 'Student',
    "native_language" TEXT NOT NULL DEFAULT 'cs',
    "target_level" TEXT NOT NULL DEFAULT 'B1',
    "recurring_errors" TEXT NOT NULL DEFAULT '[]',
    "vocabulary" TEXT NOT NULL DEFAULT '[]',
    "topic_preferences" TEXT NOT NULL DEFAULT '[]',
    "last_session_at" INTEGER NULL,
    "total_sessions" INTEGER NOT NULL DEFAULT 0
  );
  CREATE TABLE "error_logs" (
    "id" INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
    "session_id" INTEGER NOT NULL REFERENCES sessions (id),
    "error_type" TEXT NOT NULL,
    "user_said" TEXT NOT NULL,
    "correct_form" TEXT NOT NULL,
    "explanation" TEXT NOT NULL,
    "timestamp" INTEGER NOT NULL
  );
  INSERT INTO sessions (id, started_at, topic_summary, total_errors) VALUES (1, 1752400000, 'Víkend na chalupě', 1);
  INSERT INTO transcripts (session_id, speaker, content, timestamp) VALUES (1, 'user', 'I go there yesterday.', 1752400010);
  INSERT INTO user_profiles (id, vocabulary, total_sessions) VALUES (1, '["cottage"]', 1);
  INSERT INTO error_logs (id, session_id, error_type, user_said, correct_form, explanation, timestamp)
    VALUES (1, 1, 'grammar', 'I go there yesterday.', 'I went there yesterday.', 'Minulý čas', 1752400010);
  PRAGMA user_version = 1;
''';

/// Co k první databázi při startech doplnila aplikace do schématu 5. Takhle vypadá databáze
/// v telefonu před převodem: sloupce má všechny, jen zapsané trochu jinak, než je píše drift.
const _repairsUpToSchema5 = '''
  ALTER TABLE user_profiles ADD COLUMN memory_briefing TEXT;
  CREATE TABLE flashcards (
    id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
    error_log_id INTEGER REFERENCES error_logs (id),
    front_text TEXT NOT NULL,
    back_text TEXT NOT NULL,
    explanation TEXT NOT NULL,
    error_type TEXT NOT NULL DEFAULT 'grammar',
    source_sentence TEXT,
    interval_days INTEGER NOT NULL DEFAULT 1,
    repetition_count INTEGER NOT NULL DEFAULT 0,
    mastery_score REAL NOT NULL DEFAULT 0.0,
    next_review_at INTEGER NOT NULL,
    created_at INTEGER NOT NULL
  );
  ALTER TABLE transcripts ADD COLUMN in_flashcard INTEGER NOT NULL DEFAULT 0;
  ALTER TABLE error_logs ADD COLUMN in_flashcard INTEGER NOT NULL DEFAULT 0;
  ALTER TABLE user_profiles ADD COLUMN user_facts TEXT NOT NULL DEFAULT '[]';
  ALTER TABLE user_profiles ADD COLUMN prepared_topic TEXT;
  ALTER TABLE sessions ADD COLUMN estimated_level TEXT;
  ALTER TABLE error_logs ADD COLUMN category TEXT;
  ALTER TABLE sessions ADD COLUMN student_words INTEGER;
  ALTER TABLE sessions ADD COLUMN tutor_words INTEGER;
  ALTER TABLE sessions ADD COLUMN level_detail TEXT;
  ALTER TABLE sessions ADD COLUMN level_reason TEXT;
  ALTER TABLE user_profiles ADD COLUMN prepared_topic_at INTEGER;
  UPDATE sessions SET estimated_level = 'B1', student_words = 120, level_detail = 'B1-';
  UPDATE user_profiles SET user_facts = '["Má chalupu"]', prepared_topic_at = 1760000000;
  INSERT INTO flashcards (error_log_id, front_text, back_text, explanation, mastery_score, repetition_count, next_review_at, created_at)
    VALUES (1, 'Včera jsem tam šel.', 'I went there yesterday.', 'Minulý čas', 0.6, 3, 1760000000, 1752400020);
  PRAGMA user_version = 5;
''';

void main() {
  late Directory tempDir;
  late File dbFile;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('aj_tudor_db_');
    dbFile = File(p.join(tempDir.path, 'db.sqlite'));
  });

  tearDown(() async {
    await tempDir.delete(recursive: true);
  });

  /// Pustí [sql] nad souborem databáze, když ho aplikace nemá otevřený.
  void raw(String sql) {
    final database = sqlite3.open(dbFile.path);
    try {
      database.execute(sql);
    } finally {
      database.close();
    }
  }

  int userVersion() {
    final database = sqlite3.open(dbFile.path);
    try {
      return database.userVersion;
    } finally {
      database.close();
    }
  }

  /// Otevře databázi jako aplikace při startu, provede [body] a zase ji zavře.
  Future<T> withApp<T>(Future<T> Function(AppDatabase db) body) async {
    final db = AppDatabase.forTesting(NativeDatabase(dbFile));
    try {
      return await body(db);
    } finally {
      await db.close();
    }
  }

  /// Databáze ze schématu 5 (listopad 2026) s lekcí, chybou a kartičkami [cards]
  /// (anglický text, zvládnutí).
  Future<void> olderDatabaseWithCards(List<(String, double)> cards, {int? firstCardErrorId}) async {
    await withApp((db) => db.select(db.sessions).get());
    raw('''
      INSERT INTO sessions (id, started_at) VALUES (1, 1760000000);
      INSERT INTO transcripts (id, session_id, speaker, content, timestamp) VALUES (1, 1, 'user', 'The gras is green.', 1760000001);
      INSERT INTO error_logs (id, session_id, error_type, user_said, correct_form, explanation, timestamp)
        VALUES (1, 1, 'vocabulary', 'The gras is green.', 'grass', '', 1760000001);
    ''');
    for (final (index, (backText, mastery)) in cards.indexed) {
      raw('''
        INSERT INTO flashcards (error_log_id, front_text, back_text, explanation, mastery_score, source_sentence, next_review_at, created_at)
        VALUES (${index == 0 ? firstCardErrorId : null}, 'zadání', '$backText', '', $mastery, 'The gras is green.', 1760000002, 1760000002);
      ''');
    }
    raw('PRAGMA user_version = 5;');
  }

  test('a new database matches the table definitions', () async {
    await withApp((db) => db.validateDatabaseSchema());
    expect(userVersion(), 8);
  });

  test('a database from December 2026 (schema 6) gets the table with the drill history', () async {
    await withApp((db) => db.into(db.sessions).insert(SessionsCompanion.insert(startedAt: DateTime(2026, 12, 26))));
    raw('DROP TABLE drill_history; PRAGMA user_version = 6;');

    await withApp((db) async {
      await db.validateDatabaseSchema();
      expect(await db.select(db.drillHistory).get(), isEmpty);
      expect(await db.select(db.sessions).get(), hasLength(1));
    });
    expect(userVersion(), 8);
  });

  test('a database from the first version gets the missing tables and columns and keeps its data', () async {
    raw(_firstSchema);

    await withApp((db) async {
      await db.validateDatabaseSchema();

      final session = await db.select(db.sessions).getSingle();
      expect(session.topicSummary, 'Víkend na chalupě');
      expect(session.estimatedLevel, isNull);
      expect((await db.select(db.transcripts).getSingle()).inFlashcard, isFalse);
      final profile = await db.select(db.userProfiles).getSingle();
      expect(profile.vocabulary, '["cottage"]');
      expect(profile.userFacts, '[]');
      final error = await db.select(db.errorLogs).getSingle();
      expect(error.correctForm, 'I went there yesterday.');
      expect(error.inFlashcard, isFalse);
      expect(await db.select(db.flashcards).get(), isEmpty);
    });
    expect(userVersion(), 8);
  });

  test('a database repaired by the previous versions opens with all its data', () async {
    raw(_firstSchema);
    raw(_repairsUpToSchema5);

    await withApp((db) async {
      await db.validateDatabaseSchema(options: const ValidationOptions(validateColumnConstraints: false));

      final session = await db.select(db.sessions).getSingle();
      expect((session.estimatedLevel, session.levelDetail, session.studentWords), ('B1', 'B1-', 120));
      final profile = await db.select(db.userProfiles).getSingle();
      expect(profile.userFacts, '["Má chalupu"]');
      expect(profile.preparedTopicAt, DateTime.fromMillisecondsSinceEpoch(1760000000 * 1000));
      final card = await db.select(db.flashcards).getSingle();
      expect((card.backText, card.masteryScore, card.repetitionCount), ('I went there yesterday.', 0.6, 3));
      expect((await db.select(db.errorLogs).getSingle()).inFlashcard, isTrue);
    });
    expect(userVersion(), 8);
  });

  test('an upgrade interrupted halfway finishes at the next start', () async {
    // Verze se zapíše až po dokončení; část sloupců už mezitím může existovat
    raw(_firstSchema);
    raw('''
      ALTER TABLE transcripts ADD COLUMN "in_flashcard" INTEGER NOT NULL DEFAULT 0 CHECK ("in_flashcard" IN (0, 1));
      ALTER TABLE sessions ADD COLUMN "estimated_level" TEXT NULL;
    ''');

    await withApp((db) => db.validateDatabaseSchema());
    expect(userVersion(), 8);
  });

  test('the upgrade keeps the best of duplicate cards and marks what is already in cards', () async {
    await olderDatabaseWithCards([('grass', 0.2), ('house', 0.5), ('Grass ', 0.9), ('dog', 0.1)], firstCardErrorId: 1);

    await withApp((db) async {
      final cards = await db.select(db.flashcards).get();
      expect(cards.map((c) => c.backText), unorderedEquals(['house', 'Grass ', 'dog']));
      expect(cards.singleWhere((c) => c.backText == 'Grass ').masteryScore, 0.9);
      // Příznaky podle kartiček, které existovaly před sloučením
      expect((await db.select(db.errorLogs).getSingle()).inFlashcard, isTrue);
      expect((await db.select(db.transcripts).getSingle()).inFlashcard, isTrue);
    });
  });

  test('a failed repair does not keep the database from opening', () async {
    await olderDatabaseWithCards([('grass', 0.2), ('Grass', 0.9)], firstCardErrorId: 1);
    raw("""
      CREATE TRIGGER no_delete BEFORE DELETE ON flashcards
      BEGIN SELECT RAISE(ABORT, 'mazání selhalo'); END;
    """);

    await withApp((db) async {
      expect(await db.select(db.flashcards).get(), hasLength(2));
      expect((await db.select(db.errorLogs).getSingle()).inFlashcard, isTrue);
    });
    expect(userVersion(), 8);
  });

  test('the repairs do not run again at every start', () async {
    await olderDatabaseWithCards([('grass', 0.2)], firstCardErrorId: 1);
    await withApp((db) => db.select(db.flashcards).get());
    raw('UPDATE error_logs SET in_flashcard = 0;');

    await withApp((db) async {
      expect((await db.select(db.errorLogs).getSingle()).inFlashcard, isFalse);
    });
  });

  test('foreign keys are checked after every start', () async {
    for (var start = 0; start < 2; start++) {
      await withApp((db) async {
        final row = await db.customSelect('PRAGMA foreign_keys').getSingle();
        expect(row.data.values.single, 1);
      });
    }
  });
}
