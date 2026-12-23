import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:aj_tudor/core/app_theme.dart';
import 'package:aj_tudor/data/database/app_database.dart';
import 'package:aj_tudor/data/repositories/session_repository.dart';
import 'package:aj_tudor/features/settings/settings_screen.dart';
import 'package:aj_tudor/core/config_providers.dart';
import 'package:aj_tudor/data/data_providers.dart';
import 'package:aj_tudor/services/system/notification_provider.dart';

class MockSecureStorage extends Mock implements FlutterSecureStorage {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late SessionRepository repo;
  late SharedPreferences prefs;
  late MockSecureStorage mockSecureStorage;
  late Map<String, String> secureMap;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repo = SessionRepository(db);
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();

    mockSecureStorage = MockSecureStorage();
    secureMap = {};
    when(() => mockSecureStorage.read(key: any(named: 'key'))).thenAnswer((inv) async {
      return secureMap[inv.namedArguments[#key] as String];
    });
    when(() => mockSecureStorage.write(key: any(named: 'key'), value: any(named: 'value'))).thenAnswer((inv) async {
      secureMap[inv.namedArguments[#key] as String] = inv.namedArguments[#value] as String;
    });
    when(() => mockSecureStorage.delete(key: any(named: 'key'))).thenAnswer((inv) async {
      secureMap.remove(inv.namedArguments[#key] as String);
    });
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> drainTimers(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  }

  void configureViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Widget buildTestWidget({bool notificationsAllowed = true}) {
    return ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        secureStorageProvider.overrideWithValue(mockSecureStorage),
        databaseProvider.overrideWithValue(db),
        sessionRepositoryProvider.overrideWithValue(repo),
        notificationPermissionProvider.overrideWithValue(() async => notificationsAllowed),
      ],
      child: MaterialApp(
        theme: AppTheme.darkTheme,
        home: const SettingsScreen(),
      ),
    );
  }

  group('SettingsScreen Widget Tests', () {
    testWidgets('renders all sections and initial UI components',
        (WidgetTester tester) async {
      configureViewport(tester);
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      // App bar / screen title and PillTabs
      expect(find.text('Profil'), findsOneWidget);
      expect(find.text('Nastavení'), findsOneWidget);
      expect(find.text('Můj profil'), findsOneWidget);

      // Section labels
      expect(find.text('Konfigurace umělé inteligence'), findsOneWidget);
      // Aplikace je jen tmavá, volba vzhledu není
      expect(find.text('Vzhled aplikace'), findsNothing);
      expect(find.text('Upozornění a připomínky'), findsOneWidget);
      expect(find.text('Hlasové a konverzační nastavení'), findsOneWidget);

      // Initial API key state (not set)
      expect(find.text('Není nastaven žádný klíč. Aplikace nebude fungovat.'), findsOneWidget);
      expect(find.text('Vložit API klíč'), findsOneWidget);

      // Reminders switch
      expect(find.text('Denní připomínky'), findsOneWidget);

      await drainTimers(tester);
    });

    testWidgets('edits and saves Gemini API key', (WidgetTester tester) async {
      configureViewport(tester);
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      // Tap 'Vložit API klíč'
      await tester.tap(find.text('Vložit API klíč'));
      await tester.pumpAndSettle();

      // Enter key into text field
      final textField = find.byType(TextField);
      expect(textField, findsOneWidget);

      await tester.enterText(textField, 'AIzaSyTestKeyValid123');
      await tester.pump();

      // Tap 'Uložit'
      await tester.tap(find.text('Uložit'));
      await tester.pumpAndSettle();

      // Verify SnackBar
      expect(find.text('API klíč úspěšně uložen! ✅'), findsOneWidget);

      // Verify updated state in secure storage and UI
      expect(secureMap['gemini_api_key'], 'AIzaSyTestKeyValid123');
      expect(find.text('Klíč je uložen a připraven k použití.'), findsOneWidget);
      expect(find.text('Změnit API klíč'), findsOneWidget);

      await drainTimers(tester);
    });

    testWidgets('toggles reminders switch and reveals extra reminder settings',
        (WidgetTester tester) async {
      configureViewport(tester);
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      // Initially time and annoying mode are not shown
      expect(find.text('Čas upozornění'), findsNothing);
      expect(find.text('Otravný režim 😈'), findsNothing);

      // Find switch for reminders and toggle it
      final remindersTile = find.widgetWithText(SwitchListTile, 'Denní připomínky');
      expect(remindersTile, findsOneWidget);

      await tester.tap(remindersTile);
      await tester.pumpAndSettle();

      // Now extra settings should appear
      expect(find.text('Čas upozornění'), findsOneWidget);
      expect(find.text('Otravný režim 😈'), findsOneWidget);

      await drainTimers(tester);
    });

    testWidgets('reminders stay off when the phone does not allow notifications', (WidgetTester tester) async {
      configureViewport(tester);
      await tester.pumpWidget(buildTestWidget(notificationsAllowed: false));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(SwitchListTile, 'Denní připomínky'));
      await tester.pumpAndSettle();

      expect(find.text('Čas upozornění'), findsNothing);
      expect(prefs.getBool('reminders_enabled'), isNot(true));
      expect(find.textContaining('nepovoluje notifikace'), findsOneWidget);

      await drainTimers(tester);
    });

    testWidgets('switches to Můj profil tab and displays the profile section',
        (WidgetTester tester) async {
      configureViewport(tester);
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Můj profil'));
      await tester.pumpAndSettle();

      expect(find.text('Můj profil a paměť tutora'), findsOneWidget);

      await drainTimers(tester);
    });

    for (final (width, voice, voiceLabel, patience, patienceLabel) in [
      (360.0, 'Puck', 'Puck (Male)', 1500, 'Trpělivá (1 500 ms)'),
      (320.0, 'Aoede', 'Aoede (Female)', 2000, 'Extra trpělivá (2 000 ms)'),
    ]) {
      testWidgets('voice settings keep readable titles on a ${width.round()} px wide screen', (tester) async {
        tester.view.physicalSize = Size(width * 3, 1000 * 3);
        tester.view.devicePixelRatio = 3.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        SharedPreferences.setMockInitialValues({'gemini_voice': voice, 'speech_silence_duration_ms': patience});
        prefs = await SharedPreferences.getInstance();

        await tester.pumpWidget(buildTestWidget());
        await tester.pump(const Duration(milliseconds: 100));
        // Hlasové nastavení je pod okrajem displeje
        await tester.drag(find.byType(ListView), const Offset(0, -350));
        await tester.pump(const Duration(milliseconds: 100));

        expect(tester.getRect(find.text('Hlas učitele')).width, greaterThan(80));
        expect(tester.getRect(find.text('Trpělivost učitele (čas na rozmyšlenou)')).width, greaterThan(150));
        expect(find.text(voiceLabel), findsOneWidget);
        expect(find.text(patienceLabel), findsOneWidget);

        await drainTimers(tester);
      });
    }
  });
}

