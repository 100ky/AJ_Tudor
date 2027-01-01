import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:aj_tudor/core/config_providers.dart';
import 'package:aj_tudor/data/data_providers.dart';
import 'package:aj_tudor/data/database/app_database.dart';
import 'package:aj_tudor/features/settings/profile_settings_controller.dart';

void main() {
  late AppDatabase db;
  late ProviderContainer container;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        databaseProvider.overrideWithValue(db),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  test('a memory reset clears the profile, the topics and the drill history, lessons stay', () async {
    final day = DateTime(2026, 12, 1);
    final sessionId = await db.into(db.sessions).insert(SessionsCompanion.insert(startedAt: day));
    await db.into(db.userProfiles).insert(UserProfilesCompanion.insert(
          id: const Value(1),
          memoryBriefing: const Value('Mluví o cestování.'),
          recurringErrors: const Value('["in this moment"]'),
        ));
    await db.into(db.topicHistory).insert(
        TopicHistoryCompanion.insert(sessionId: sessionId, area: 'travel', title: 'Dovolená', discussedAt: day));
    await db.into(db.drillHistory).insert(
        DrillHistoryCompanion.insert(czech: 'Včera jsem byl doma.', focus: 'tense', practisedAt: day));

    await container.read(profileSettingsControllerProvider).resetMemory();

    final profile = await db.select(db.userProfiles).getSingle();
    expect(profile.memoryBriefing, isNull);
    expect(profile.recurringErrors, '[]');
    expect(await db.select(db.topicHistory).get(), isEmpty);
    expect(await db.select(db.drillHistory).get(), isEmpty);
    expect(await db.select(db.sessions).get(), hasLength(1));
  });
}
