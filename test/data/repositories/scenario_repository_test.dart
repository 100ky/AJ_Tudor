import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:aj_tudor/data/database/app_database.dart';
import 'package:aj_tudor/data/repositories/scenario_repository.dart';

void main() {
  late AppDatabase db;
  late ScenarioRepository repo;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repo = ScenarioRepository(db);
  });

  tearDown(() async {
    await db.close();
  });

  group('ScenarioRepository', () {
    /// Scénář, jak ho vrátí plánování. [externalId] mu dává model.
    Scenario planned(String externalId, String title) => Scenario(
          id: 0,
          externalId: externalId,
          title: title,
          description: 'Popis',
          tutorInstruction: 'Act as airline staff',
          difficulty: 'medium',
          isUsed: false,
          createdAt: DateTime.now(),
        );

    Future<List<String>> offered() async =>
        [for (final s in await repo.watchAvailableScenarios().first) s.title];

    test('replaceScenarios replaces the planned scenarios that were not used yet', () async {
      await repo.replaceScenarios([planned('hotel', 'V hotelu'), planned('cafe', 'V kavárně')]);
      final hotel = (await repo.watchAvailableScenarios().first).first;
      await repo.markScenarioUsed(hotel.id);

      // „custom_“ na začátku může dát svému scénáři i model
      await repo.replaceScenarios([planned('custom_pizza', 'V pizzerii')]);
      expect(await offered(), ['V pizzerii']);
      await repo.replaceScenarios([planned('airport', 'Na letišti')]);
      expect(await offered(), ['Na letišti']);

      // Použitý scénář v databázi zůstává
      final all = await db.select(db.scenarios).get();
      expect({for (final s in all) s.title: s.isUsed}, {'V hotelu': true, 'Na letišti': false});
    });

    test('replaceScenarios keeps the scenario the student made up until it is used', () async {
      final own = await repo.insertScenario(
        title: 'Reklamace bot',
        description: 'Popis',
        tutorInstruction: 'Act as a shop assistant',
      );
      expect(own.isCustom, isTrue);

      // Dřív vlastní scénář smazalo první plánování po další lekci
      await repo.replaceScenarios([planned('hotel', 'V hotelu')]);
      await repo.replaceScenarios([planned('airport', 'Na letišti')]);
      expect(await offered(), ['Reklamace bot', 'Na letišti']);

      await repo.markScenarioUsed(own.id);
      expect(await offered(), ['Na letišti']);
    });

    test('deleteScenario removes only the given scenario', () async {
      final own = await repo.insertScenario(title: 'Reklamace bot', description: '', tutorInstruction: 'Act');
      await repo.replaceScenarios([planned('hotel', 'V hotelu')]);

      await repo.deleteScenario(own.id);

      expect(await offered(), ['V hotelu']);
    });

    test('insertScenario inserts custom scenario into database without wiping existing', () async {
      final scenario = await repo.insertScenario(
        title: 'Pohovor v IT firmě',
        description: 'Role-play technického pohovoru.',
        tutorInstruction: 'Act as a friendly interviewer asking about Flutter.',
        difficulty: 'hard',
      );

      expect(scenario.id, greaterThan(0));
      expect(scenario.title, 'Pohovor v IT firmě');
      expect(scenario.difficulty, 'hard');

      final available = await repo.watchAvailableScenarios().first;
      expect(available.any((s) => s.id == scenario.id), true);
    });
  });
}
