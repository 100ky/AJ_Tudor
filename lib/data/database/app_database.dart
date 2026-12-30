import 'dart:io';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../../core/utils/logger.dart';
import 'tables/sessions.dart';
import 'tables/transcripts.dart';
import 'tables/user_profiles.dart';
import 'tables/error_logs.dart';
import 'tables/scenarios.dart';
import 'tables/flashcards.dart';
import 'tables/session_issues.dart';
import 'tables/topic_history.dart';
import 'tables/drill_history.dart';

part 'app_database.g.dart';

/// Hlavní třída databáze aplikace využívající knihovnu Drift (SQLite).
/// 
/// Obsahuje definice všech tabulek a zajišťuje připojení k souboru databáze.
/// Tabulky jsou importovány z oddělených souborů v adresáři 'tables/'.
@DriftDatabase(tables: [
  Sessions,
  Transcripts,
  UserProfiles,
  ErrorLogs,
  Scenarios,
  Flashcards,
  SessionIssues,
  TopicHistory,
  DrillHistory,
])
class AppDatabase extends _$AppDatabase {
  /// Inicializuje databázi a otevírá připojení k souboru.
  AppDatabase() : super(_openConnection());

  /// Konstruktor pro testy s in-memory databází.
  AppDatabase.forTesting(super.e);

  /// Soubor databáze ve složce dokumentů aplikace. Jmenují ho i pravidla zálohy Androidu
  /// v `android/app/src/main/res/xml/`, při přejmenování upravte i je.
  static const String fileName = 'db.sqlite';

  /// Verze schématu. Po každé změně tabulek ji zvyšte: při příštím otevření se databáze
  /// v telefonu převede (nové tabulky i sloupce doplní [_upgrade] samo) a převod ověří
  /// `test/data/database/app_database_test.dart`.
  @override
  int get schemaVersion => 8;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onUpgrade: (m, from, to) => _upgrade(m, from),
        // SQLite cizí klíče bez toho nehlídá, zapínají se pro každé spojení zvlášť
        beforeOpen: (details) => customStatement('PRAGMA foreign_keys = ON'),
      );

  /// Převede databázi ze starší verze aplikace, i tu obnovenou ze starší zálohy.
  ///
  /// Číslo verze se do souboru zapíše až po dokončení. Přerušený převod proto při dalším
  /// otevření proběhne znovu a každý jeho krok musí jít pustit opakovaně.
  Future<void> _upgrade(Migrator m, int from) async {
    await m.createAll(); // jen tabulky, které chybí
    await _addMissingColumns(m);
    if (from < 6) await _repairFlashcards();
  }

  /// Doplní sloupce, které tabulkám proti jejich definici chybí.
  ///
  /// Nový sloupec musí být nepovinný, nebo mít výchozí hodnotu, jinak ho SQLite k existujícím
  /// řádkům nepřidá.
  Future<void> _addMissingColumns(Migrator m) async {
    for (final table in allTables) {
      final info = await customSelect('PRAGMA table_info("${table.actualTableName}")').get();
      final existing = {for (final column in info) column.read<String>('name')};
      for (final column in table.$columns) {
        if (!existing.contains(column.name)) await m.addColumn(table, column);
      }
    }
  }

  /// Opraví kartičky z verzí do schématu 5. Dnešní kartičky to nepotřebují: příznaky dostanou
  /// při vzniku a duplicitu odmítne `FlashcardRepository.addFlashcard`.
  ///
  /// Nepovedená oprava se jen zapíše do logu. Aplikace se dá používat i bez ní, kdežto výjimka
  /// by databázi vůbec neotevřela.
  Future<void> _repairFlashcards() async {
    const repairs = [
      // Chyby a věty, které už na kartičce jsou, se nenabízejí znovu
      '''
      UPDATE error_logs SET in_flashcard = 1
      WHERE id IN (SELECT error_log_id FROM flashcards WHERE error_log_id IS NOT NULL);
      ''',
      '''
      UPDATE transcripts SET in_flashcard = 1
      WHERE content IN (SELECT source_sentence FROM flashcards WHERE source_sentence IS NOT NULL);
      ''',
      // Z kartiček se stejným anglickým textem zůstane ta nejlépe zvládnutá
      '''
      DELETE FROM flashcards
      WHERE id NOT IN (
        SELECT id FROM (
          SELECT id, ROW_NUMBER() OVER (
            PARTITION BY LOWER(TRIM(back_text))
            ORDER BY mastery_score DESC, interval_days DESC, id ASC
          ) AS rnk
          FROM flashcards
        ) ranked
        WHERE rnk = 1
      );
      ''',
    ];
    for (final repair in repairs) {
      try {
        await customStatement(repair);
      } catch (e, stack) {
        L.e('Oprava kartiček při převodu databáze se nepovedla', e, stack);
      }
    }
  }
}

/// Pomocná funkce pro otevření připojení k databázovému souboru.
/// 
/// Na Androidu a iOS ukládá data do systémové složky dokumentů.
LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    // Získání cesty ke složce dokumentů aplikace
    final dbFolder = await getApplicationDocumentsDirectory();
    final file = File(p.join(dbFolder.path, AppDatabase.fileName));

    // Nastavení dočasné složky pro SQLite (řeší problémy s některými verzemi Androidu)
    final cachebase = (await getTemporaryDirectory()).path;
    sqlite3.tempDirectory = cachebase;

    // Vytvoření nativního připojení, které běží na pozadí (neblokuje UI)
    return NativeDatabase.createInBackground(file);
  });
}
