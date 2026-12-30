import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:aj_tudor/core/utils/calendar_days.dart';
import 'package:aj_tudor/data/database/app_database.dart';
import 'package:aj_tudor/data/repositories/drill_repository.dart';

void main() {
  late AppDatabase db;
  late DrillRepository repo;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repo = DrillRepository(db);
  });

  tearDown(() => db.close());

  Future<List<DrilledSentence>> all() => db.select(db.drillHistory).get();

  /// Uloží nezvládnutou větu, která je na řadě už [days] dní.
  Future<void> addDue(String czech, {String focus = 'tense', int days = 0}) {
    final due = DateTime.now().subtract(Duration(days: days, minutes: 1));
    return db.into(db.drillHistory).insert(DrillHistoryCompanion.insert(
          czech: czech,
          focus: focus,
          practisedAt: due.subtract(const Duration(days: 2)),
          nextReviewAt: Value(due),
        ));
  }

  group('DrillRepository', () {
    test('a failed sentence comes back in two days, from the start of the day', () async {
      await repo.saveResult(czech: 'Včera jsem byl doma.', focus: 'tense', correct: false);

      final sentence = (await all()).single;
      expect(sentence.czech, 'Včera jsem byl doma.');
      expect(sentence.focus, 'tense');
      expect(calendarDaysBetween(DateTime.now(), sentence.nextReviewAt!), 2);
      expect((sentence.nextReviewAt!.hour, sentence.nextReviewAt!.minute), (0, 0));
      expect(await repo.getDue(limit: 5), isEmpty);
    });

    test('a sentence translated right is remembered, but does not come back', () async {
      await repo.saveResult(czech: 'Mám hlad.', focus: 'tense', correct: true);

      expect((await all()).single.nextReviewAt, isNull);
      expect(await repo.getRecent(limit: 5), ['Mám hlad.']);
    });

    test('a returned sentence stops coming once it is right, and comes back again when it is not', () async {
      await addDue('Včera jsem byl doma.');
      await addDue('Přišla pozdě.');

      await repo.saveResult(czech: 'Včera jsem byl doma.', focus: 'tense', correct: true);
      await repo.saveResult(czech: 'Přišla pozdě.', focus: 'tense', correct: false);

      expect({for (final s in await all()) s.czech: s.nextReviewAt == null},
          {'Včera jsem byl doma.': true, 'Přišla pozdě.': false});
      expect(await repo.getDue(limit: 5), isEmpty);
    });

    test('the longest waiting sentences come first', () async {
      await addDue('včera', days: 1);
      await addDue('před týdnem', days: 7);
      await addDue('před třemi dny', days: 3);

      expect((await repo.getDue(limit: 2)).map((s) => s.czech), ['před týdnem', 'před třemi dny']);
      expect((await repo.watchDue().first).map((s) => s.czech), ['před týdnem', 'před třemi dny', 'včera']);
    });

    test('a topic takes only its own sentences', () async {
      await addDue('Kdybych měl čas, přijdu.', focus: 'Podmínkové věty', days: 1);
      await addDue('Včera jsem byl doma.', days: 5);

      final due = await repo.getDue(limit: 2, focus: 'Podmínkové věty');
      expect(due.map((s) => s.czech), ['Kdybych měl čas, přijdu.']);
    });

    test('the last practised sentences are listed from the newest', () async {
      await addDue('před třemi dny', days: 3);
      await addDue('před týdnem', days: 7);
      await repo.saveResult(czech: 'dnes', focus: 'tense', correct: true);

      expect(await repo.getRecent(limit: 2), ['dnes', 'před třemi dny']);
    });
  });
}
