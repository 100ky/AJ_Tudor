import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;
import 'package:aj_tudor/services/notifications/notification_service.dart';

void main() {
  late tz.Location prague;

  setUpAll(() {
    tz.initializeTimeZones();
    prague = tz.getLocation('Europe/Prague');
  });

  group('NotificationService.nextReminderTime', () {
    test('the reminder time is local, not UTC', () {
      final winter = NotificationService.nextReminderTime(tz.TZDateTime(prague, 2026, 12, 13, 10), 18, 0);
      expect(winter.toUtc(), DateTime.utc(2026, 12, 13, 17));

      final summer = NotificationService.nextReminderTime(tz.TZDateTime(prague, 2026, 7, 13, 10), 18, 0);
      expect(summer.toUtc(), DateTime.utc(2026, 7, 13, 16));
    });

    test('a time that already passed today moves to tomorrow', () {
      final next = NotificationService.nextReminderTime(tz.TZDateTime(prague, 2026, 12, 31, 18, 30), 18, 0);
      expect(next, tz.TZDateTime(prague, 2027, 1, 1, 18));
    });

    test('the clock change does not shift the reminder', () {
      // V noci na 28. 3. 2027 se přechází na letní čas, den má jen 23 hodin
      final next = NotificationService.nextReminderTime(tz.TZDateTime(prague, 2027, 3, 27, 19), 18, 0);
      expect((next.day, next.hour), (28, 18));
    });
  });

  test('the manifest declares the receivers that deliver scheduled reminders', () {
    // Plugin je sám nedeklaruje. Do 13. 12. 2026 tu chyběly a připomínky nikdy nepřišly.
    final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    expect(manifest, contains('com.dexterous.flutterlocalnotifications.ScheduledNotificationReceiver'));
    expect(manifest, contains('com.dexterous.flutterlocalnotifications.ScheduledNotificationBootReceiver'));
    expect(manifest, contains('android.permission.RECEIVE_BOOT_COMPLETED'));
  });
}
