import 'package:drift/drift.dart';
import '../database/app_database.dart';
import '../../core/failure.dart';
import '../../core/utils/result.dart';
import '../../core/utils/logger.dart';

/// Repozitář lekcí (sessions), jejich transkriptů a zaznamenaných chyb.
///
/// Zapouzdřuje přímé volání databáze a poskytuje čisté rozhraní pro zbytek aplikace.
/// Využívá třídu [Result] pro bezpečné zpracování chyb.
class SessionRepository {
  final AppDatabase _db;

  /// Inicializuje repozitář s instancí databáze.
  SessionRepository(this._db);

  /// Vytvoří novou lekci (session) v databázi a vrátí její ID.
  /// 
  /// Automaticky nastaví čas zahájení na aktuální čas.
  Future<Result<int>> startNewSession() async {
    try {
      final id = await _db.into(_db.sessions).insert(
        SessionsCompanion.insert(
          startedAt: DateTime.now(),
        ),
      );
      return Result.success(id);
    } catch (e, stack) {
      L.e('Chyba při zakládání session', e, stack);
      return Result.failure(DatabaseFailure('Nepodařilo se založit novou lekci.'));
    }
  }

  /// Přidá záznam promluvy (textu) do historie dané lekce.
  /// 
  /// [speaker] může být 'user' (student) nebo 'tutor' (AI). [timestamp] určuje pořadí
  /// v přepisu – replika uložená později (po opravném přepisu) dostane čas, kdy zazněla.
  Future<Result<void>> addTranscript({
    required int sessionId,
    required String speaker,
    required String content,
    DateTime? timestamp,
  }) async {
    try {
      await _db.into(_db.transcripts).insert(
        TranscriptsCompanion.insert(
          sessionId: sessionId,
          speaker: speaker,
          content: content,
          timestamp: timestamp ?? DateTime.now(),
        ),
      );
      return Result.success(null);
    } catch (e, stack) {
      L.e('Chyba při ukládání transkriptu', e, stack);
      return Result.failure(DatabaseFailure('Nepodařilo se uložit historii hovoru.'));
    }
  }

  /// Označí lekci jako ukončenou a uloží čas konce.
  Future<Result<void>> closeSession(int sessionId) async {
    try {
      await (_db.update(_db.sessions)..where((t) => t.id.equals(sessionId))).write(
        SessionsCompanion(
          endedAt: Value(DateTime.now()),
        ),
      );
      return Result.success(null);
    } catch (e, stack) {
      L.e('Chyba při uzavírání session', e, stack);
      return Result.failure(DatabaseFailure('Nepodařilo se korektně ukončit lekci.'));
    }
  }

  /// Lekce podle ID, null když neexistuje.
  Future<Session?> getSession(int sessionId) =>
      (_db.select(_db.sessions)..where((t) => t.id.equals(sessionId))).getSingleOrNull();

  /// Zda po lekci [sessionId] proběhla ještě další, ve které student mluvil.
  Future<bool> hasLaterLesson(int sessionId) async {
    final later = await (_db.select(_db.transcripts)
          ..where((t) => t.sessionId.isBiggerThanValue(sessionId) & t.speaker.equals('user'))
          ..limit(1))
        .get();
    return later.isNotEmpty;
  }

  /// Načte všechny textové záznamy (transkripty) pro konkrétní lekci.
  Future<List<Transcript>> getTranscripts(int sessionId) async {
    return await (_db.select(_db.transcripts)
          ..where((t) => t.sessionId.equals(sessionId))
          ..orderBy([(t) => OrderingTerm.asc(t.timestamp)]))
        .get();
  }

  /// Načte transkripty z posledních N sezení pro kontextovou analýzu historie.
  Future<List<Transcript>> getRecentTranscripts({int sessionLimit = 3}) async {
    final recentSessions = await (_db.select(_db.sessions)
          ..orderBy([(t) => OrderingTerm.desc(t.startedAt)])
          ..limit(sessionLimit))
        .get();

    if (recentSessions.isEmpty) return [];

    final sessionIds = recentSessions.map((s) => s.id).toList();

    return await (_db.select(_db.transcripts)
          ..where((t) => t.sessionId.isIn(sessionIds))
          ..orderBy([(t) => OrderingTerm.asc(t.timestamp)]))
        .get();
  }

  /// Načte všechny transkripty studenta (speaker = 'user') napříč historií pro extrakci profilových dat.
  Future<List<Transcript>> getAllUserTranscripts({int limit = 100}) async {
    return await (_db.select(_db.transcripts)
          ..where((t) => t.speaker.equals('user'))
          ..orderBy([(t) => OrderingTerm.desc(t.timestamp)])
          ..limit(limit))
        .get();
  }

  /// Sleduje všechny textové záznamy pro konkrétní lekci v reálném čase.
  Stream<List<Transcript>> watchTranscripts(int sessionId) {
    return (_db.select(_db.transcripts)
          ..where((t) => t.sessionId.equals(sessionId))
          ..orderBy([(t) => OrderingTerm.asc(t.timestamp)]))
        .watch();
  }

  /// Sleduje chyby zaznamenané v konkrétní lekci v reálném čase.
  Stream<List<ErrorLog>> watchErrorLogs(int sessionId) {
    return (_db.select(_db.errorLogs)
          ..where((t) => t.sessionId.equals(sessionId))
          ..orderBy([(t) => OrderingTerm.asc(t.timestamp)]))
        .watch();
  }

  /// Aktualizuje výsledky analýzy lekce (shrnutí, plynulost, počet chyb).
  /// 
  /// Volá se typicky po skončení lekce, kdy AI provede vyhodnocení celého hovoru.
  Future<void> updateSessionAnalysis({
    required int sessionId,
    required String topicSummary,
    required double fluencyScore,
    required int totalErrors,
    String? estimatedLevel,
    String? levelDetail,
    String? levelReason,
  }) async {
    await (_db.update(_db.sessions)..where((t) => t.id.equals(sessionId))).write(
      SessionsCompanion(
        topicSummary: Value(topicSummary),
        fluencyScore: Value(fluencyScore),
        totalErrors: Value(totalErrors),
        estimatedLevel: estimatedLevel == null ? const Value.absent() : Value(estimatedLevel),
        levelDetail: levelDetail == null ? const Value.absent() : Value(levelDetail),
        levelReason: levelReason == null ? const Value.absent() : Value(levelReason),
      ),
    );
  }

  /// Uloží, kolik slov v lekci řekl student a kolik tutor, a kolik měl student replik.
  Future<void> updateSessionWordCounts({
    required int sessionId,
    required int studentWords,
    required int tutorWords,
    int? studentReplies,
  }) async {
    await (_db.update(_db.sessions)..where((t) => t.id.equals(sessionId))).write(
      SessionsCompanion(
        studentWords: Value(studentWords),
        tutorWords: Value(tutorWords),
        totalUserUtterances: studentReplies == null ? const Value.absent() : Value(studentReplies),
      ),
    );
  }

  /// Chyby z posledních [lessons] lekcí, které rozbor už dělil podle druhů (uložil počty slov).
  Future<List<ErrorLog>> getRecentCategorizedErrors({int lessons = 5}) async {
    final recent = await (_db.select(_db.sessions)
          ..where((t) => t.studentWords.isNotNull())
          ..orderBy([(t) => OrderingTerm.desc(t.startedAt), (t) => OrderingTerm.desc(t.id)])
          ..limit(lessons))
        .get();
    if (recent.isEmpty) return const [];
    return (_db.select(_db.errorLogs)..where((t) => t.sessionId.isIn([for (final s in recent) s.id]))).get();
  }

  /// Úrovně odhadnuté rozborem posledních [limit] lekcí, od nejnovější. Lekce, ve kterých
  /// student řekl méně než [minStudentWords] slov, se nepočítají.
  Future<List<String>> getRecentEstimatedLevels({int limit = 5, int minStudentWords = 0}) async {
    final rows = await (_db.select(_db.sessions)
          ..where((t) =>
              t.estimatedLevel.isNotNull() &
              (minStudentWords == 0 ? const Constant(true) : t.studentWords.isBiggerOrEqualValue(minStudentWords)))
          ..orderBy([(t) => OrderingTerm.desc(t.startedAt), (t) => OrderingTerm.desc(t.id)])
          ..limit(limit))
        .get();
    return [for (final row in rows) row.estimatedLevel!];
  }

  /// Uloží záznam o gramatické nebo výslovnostní chybě uživatele.
  Future<Result<int>> addErrorLog({
    required int sessionId,
    required String errorType,
    required String userSaid,
    required String correctForm,
    required String explanation,
    String? category,
  }) async {
    try {
      final id = await _db.into(_db.errorLogs).insert(
        ErrorLogsCompanion.insert(
          sessionId: sessionId,
          errorType: errorType,
          userSaid: userSaid,
          correctForm: correctForm,
          explanation: explanation,
          timestamp: DateTime.now(),
          category: Value(category),
        ),
      );
      return Result.success(id);
    } catch (e, stack) {
      L.e('Chyba při ukládání logu chyby', e, stack);
      return Result.failure(DatabaseFailure('Nepodařilo se zaznamenat chybu.'));
    }
  }

  /// Smaže výsledek předchozího rozboru lekce: její chyby a kartičky z nich, které student
  /// ještě neprocvičil. Procvičené kartičky zůstanou, jen se odpojí od smazané chyby.
  Future<({int errors, int cards})> clearSessionAnalysis(int sessionId) {
    return _db.transaction(() async {
      final errors = await (_db.select(_db.errorLogs)..where((t) => t.sessionId.equals(sessionId))).get();
      if (errors.isEmpty) return (errors: 0, cards: 0);
      final errorIds = [for (final e in errors) e.id];
      final cards = await (_db.delete(_db.flashcards)
            ..where((t) => t.errorLogId.isIn(errorIds) & t.repetitionCount.equals(0) & t.masteryScore.equals(0.0)))
          .go();
      await _deleteErrorLogs(sessionId);
      return (errors: errors.length, cards: cards);
    });
  }

  /// Smaže chyby lekce. Kartičky z nich zůstanou, jen se od nich odpojí: chybu, na kterou
  /// kartička odkazuje, databáze smazat nedovolí.
  Future<void> _deleteErrorLogs(int sessionId) async {
    final errorIds = _db.selectOnly(_db.errorLogs)
      ..addColumns([_db.errorLogs.id])
      ..where(_db.errorLogs.sessionId.equals(sessionId));
    await (_db.update(_db.flashcards)..where((t) => t.errorLogId.isInQuery(errorIds)))
        .write(const FlashcardsCompanion(errorLogId: Value(null)));
    await (_db.delete(_db.errorLogs)..where((t) => t.sessionId.equals(sessionId))).go();
  }

  /// Načte všechny chyby zaznamenané v konkrétní lekci.
  Future<List<ErrorLog>> getErrorLogs(int sessionId) async {
    return await (_db.select(_db.errorLogs)..where((t) => t.sessionId.equals(sessionId))).get();
  }

  /// Uloží problém, který student nahlásil u lekce, volitelně u konkrétní repliky [transcriptId].
  Future<Result<int>> addSessionIssue({
    required int sessionId,
    required String note,
    int? transcriptId,
  }) async {
    try {
      final id = await _db.into(_db.sessionIssues).insert(
        SessionIssuesCompanion.insert(
          sessionId: sessionId,
          transcriptId: Value(transcriptId),
          note: note,
          createdAt: DateTime.now(),
        ),
      );
      L.i('Nahlášen problém u session $sessionId${transcriptId != null ? ' (replika $transcriptId)' : ''}: "$note"');
      return Result.success(id);
    } catch (e, stack) {
      L.e('Chyba při ukládání nahlášeného problému', e, stack);
      return Result.failure(DatabaseFailure('Nepodařilo se uložit popis problému.'));
    }
  }

  /// Sleduje problémy nahlášené u lekce (nejstarší první).
  Stream<List<SessionIssue>> watchSessionIssues(int sessionId) {
    return (_db.select(_db.sessionIssues)
          ..where((t) => t.sessionId.equals(sessionId))
          ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
        .watch();
  }

  /// Sleduje všechny zaznamenané chyby (např. pro zobrazení v dashboardu statistik).
  Stream<List<ErrorLog>> watchAllErrorLogs() {
    return (_db.select(_db.errorLogs)..orderBy([(t) => OrderingTerm.desc(t.timestamp)])).watch();
  }

  /// Sleduje seznam všech absolvovaných lekcí seřazený od nejnovější.
  Stream<List<Session>> watchAllSessions() {
    return (_db.select(_db.sessions)..orderBy([(t) => OrderingTerm.desc(t.startedAt)])).watch();
  }

  /// Smaže lekci a všechna související data z databáze a upozorní profil.
  /// Kartičky, které z lekce vznikly, studentovi zůstanou.
  Future<Result<void>> deleteSession(int sessionId) async {
    try {
      // Zjistíme, jestli mažeme tu úplně nejnovější (poslední) lekci.
      // DŮLEŽITÉ: musíme přidat .limit(1) – getSingleOrNull() háže
      // 'Bad state: Too many elements' pokud query vrátí více než 1 řádek.
      final latestSession = await (_db.select(_db.sessions)
            ..orderBy([(t) => OrderingTerm.desc(t.startedAt)])
            ..limit(1))
          .getSingleOrNull();

      await _db.transaction(() async {
        // Smazání nahlášených problémů (odkazují na lekci i na repliky)
        await (_db.delete(_db.sessionIssues)..where((t) => t.sessionId.equals(sessionId))).go();
        // Smazání transkriptů
        await (_db.delete(_db.transcripts)..where((t) => t.sessionId.equals(sessionId))).go();
        // Smazání logů chyb
        await _deleteErrorLogs(sessionId);
        // Smazání témat lekce z evidence témat
        await (_db.delete(_db.topicHistory)..where((t) => t.sessionId.equals(sessionId))).go();
        // Smazání samotné session
        await (_db.delete(_db.sessions)..where((t) => t.id.equals(sessionId))).go();

        // Aktualizace uživatelského profilu
        final user = await (_db.select(_db.userProfiles)..where((t) => t.id.equals(1))).getSingleOrNull();
        if (user != null) {
          int newTotal = user.totalSessions > 0 ? user.totalSessions - 1 : 0;
          
          if (latestSession != null && latestSession.id == sessionId) {
            // Pokud mažeme poslední lekci, vymažeme z paměti memoryBriefing,
            // aby agent už neodkazoval na smazanou lekci v příštím hovoru.
            await (_db.update(_db.userProfiles)..where((t) => t.id.equals(1))).write(
              UserProfilesCompanion(
                memoryBriefing: const Value(null),
                totalSessions: Value(newTotal),
              ),
            );
          } else {
            // Jinak jen snížíme počet lekcí
            await (_db.update(_db.userProfiles)..where((t) => t.id.equals(1))).write(
              UserProfilesCompanion(
                totalSessions: Value(newTotal),
              ),
            );
          }
        }
      });
      return Result.success(null);
    } catch (e, stack) {
      L.e('Chyba při mazání session', e, stack);
      return Result.failure(DatabaseFailure('Nepodařilo se smazat lekci.'));
    }
  }

  /// Načte chyby, ze kterých ještě nevznikla kartička (nejnovější první),
  /// volitelně jen z lekce [sessionId].
  Future<List<ErrorLog>> getErrorLogsWithoutFlashcard({int? sessionId}) {
    final query = _db.select(_db.errorLogs)
      ..where((t) => t.inFlashcard.equals(false))
      ..orderBy([(t) => OrderingTerm.desc(t.timestamp)]);
    if (sessionId != null) {
      query.where((t) => t.sessionId.equals(sessionId) & t.inFlashcard.equals(false));
    }
    return query.get();
  }

  /// Označí chybu jako zpracovanou do kartičky (nebo vyřazenou z generování kartiček).
  Future<void> markErrorLogInFlashcard(int errorLogId) async {
    await (_db.update(_db.errorLogs)..where((t) => t.id.equals(errorLogId)))
        .write(const ErrorLogsCompanion(inFlashcard: Value(true)));
  }
}
