import 'package:drift/drift.dart';
import '../database/app_database.dart';

/// Repozitář vět, které student v Drilu překládal.
class DrillRepository {
  /// Za kolik dní se nezvládnutá věta vrátí.
  static const int returnAfterDays = 2;

  final AppDatabase _db;

  /// Inicializuje repozitář s instancí databáze.
  DrillRepository(this._db);

  /// Sleduje nezvládnuté věty, které jsou dnes na řadě, od nejdéle čekající.
  Stream<List<DrilledSentence>> watchDue() => _due().watch();

  /// Nejvýš [limit] nezvládnutých vět, které jsou dnes na řadě, volitelně jen k tématu [focus].
  Future<List<DrilledSentence>> getDue({required int limit, String? focus}) {
    final query = _due()..limit(limit);
    if (focus != null) query.where((t) => t.focus.equals(focus));
    return query.get();
  }

  /// Zadání posledních [limit] vět, které student překládal, od nejnovější.
  Future<List<String>> getRecent({required int limit}) async {
    final query = _db.select(_db.drillHistory)
      ..orderBy([(t) => OrderingTerm.desc(t.practisedAt)])
      ..limit(limit);
    return [for (final sentence in await query.get()) sentence.czech];
  }

  /// Zapíše, jak student větu [czech] přeložil. Nezvládnutá se vrátí za [returnAfterDays] dny.
  Future<void> saveResult({required String czech, required String focus, required bool correct}) async {
    final now = DateTime.now();
    await _db.into(_db.drillHistory).insertOnConflictUpdate(
          DrillHistoryCompanion.insert(
            czech: czech,
            focus: focus,
            practisedAt: now,
            // Od začátku dne: věta z večerního drilu je na řadě hned ráno
            nextReviewAt: Value(correct ? null : DateTime(now.year, now.month, now.day + returnAfterDays)),
          ),
        );
  }

  /// Smaže celou evidenci (při resetu paměti).
  Future<void> clearAll() => _db.delete(_db.drillHistory).go();

  SimpleSelectStatement<$DrillHistoryTable, DrilledSentence> _due() => _db.select(_db.drillHistory)
    ..where((t) => t.nextReviewAt.isSmallerOrEqual(currentDateAndTime))
    ..orderBy([(t) => OrderingTerm.asc(t.nextReviewAt)]);
}
