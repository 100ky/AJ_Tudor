import 'dart:math';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;
import 'package:flutter/foundation.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import '../../core/utils/logger.dart';

/// Denní připomínky lekcí jako místní notifikace telefonu.
///
/// Doručuje je přijímač pluginu z `AndroidManifest.xml`, i když aplikace neběží.
class NotificationService {
  static final FlutterLocalNotificationsPlugin _notifications = FlutterLocalNotificationsPlugin();

  static const List<String> _messages = [
    "Don't let your English get rusty! Gemini is waiting for a chat. 🤖",
    "Time for your daily dose of English! 🇬🇧",
    "Feeling talkative? Let's practice some English! 🗣️",
    "Angličtina nepočká! Pojďme si chvilku popovídat. 🚀",
    "Hey! Gemini has a new scenario for you. Check it out! ✨",
    "Just 5 minutes of speaking can make a huge difference. 📈",
    "Don't make me be annoying... oh wait, that's my job! Start training! 😈",
  ];

  static Future<void> init() async {
    tz.initializeTimeZones();
    await _useDeviceTimeZone();

    const AndroidInitializationSettings initializationSettingsAndroid =
        AndroidInitializationSettings('@mipmap/ic_launcher');
    
    const InitializationSettings initializationSettings = InitializationSettings(
      android: initializationSettingsAndroid,
    );

    await _notifications.initialize(
      settings: initializationSettings,
      onDidReceiveNotificationResponse: (details) {
        // Zde lze řešit navigaci po kliknutí na notifikaci
        debugPrint('Notifikace kliknuta: ${details.payload}');
      },
    );
  }

  /// Nastaví časové pásmo telefonu. Bez něj by se čas připomínky bral v UTC.
  static Future<void> _useDeviceTimeZone() async {
    try {
      final zone = await FlutterTimezone.getLocalTimezone();
      tz.setLocalLocation(tz.getLocation(zone.identifier));
    } catch (e, stack) {
      L.e('Nepodařilo se zjistit časové pásmo, připomínky použijí UTC', e, stack);
    }
  }

  /// Požádá o povolení posílat notifikace (Android 13+). Systém se zeptá, jen když povolení
  /// ještě není a student ho dřív trvale neodmítl. Vrací, jestli aplikace notifikace posílat smí.
  static Future<bool> requestPermission() async {
    try {
      final android =
          _notifications.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      return await android?.requestNotificationsPermission() ?? false;
    } catch (e, stack) {
      L.e('Žádost o povolení notifikací selhala', e, stack);
      return false;
    }
  }

  static Future<void> scheduleDailyReminders({
    required bool enabled,
    required bool annoyingMode,
    required String timeStr,
  }) async {
    // Nejdříve zrušíme všechny staré notifikace
    await _notifications.cancelAll();

    if (!enabled) return;
    if (!await requestPermission()) {
      L.w('Připomínky jsou zapnuté, ale telefon notifikace nepovoluje.');
    }

    final timeParts = timeStr.split(':');
    final hour = int.parse(timeParts[0]);
    final minute = int.parse(timeParts[1]);

    // Hlavní denní notifikace
    await _scheduleNotification(
      id: 0,
      title: 'AJ Tudor Training',
      body: _getRandomMessage(),
      hour: hour,
      minute: minute,
    );

    // Pokud je aktivní "Otravný režim", přidáme další notifikace
    if (annoyingMode) {
      // Notifikace ráno v 9:00 (pokud není hlavní v tu dobu)
      if (hour != 9) {
        await _scheduleNotification(
          id: 1,
          title: 'Morning English Pulse',
          body: 'Start your day with some English! ☕',
          hour: 9,
          minute: 0,
        );
      }
      
      // Notifikace večer ve 21:00
      if (hour != 21) {
        await _scheduleNotification(
          id: 2,
          title: 'Bedtime Practice',
          body: 'One last chat before sleep? Gemini is up! 🌙',
          hour: 21,
          minute: 0,
        );
      }
    }
  }

  static Future<void> _scheduleNotification({
    required int id,
    required String title,
    required String body,
    required int hour,
    required int minute,
  }) async {
    await _notifications.zonedSchedule(
      id: id,
      title: title,
      body: body,
      scheduledDate: nextReminderTime(tz.TZDateTime.now(tz.local), hour, minute),
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          'aj_tudor_reminders',
          'Training Reminders',
          channelDescription: 'Daily reminders to practice English',
          importance: Importance.max,
          priority: Priority.high,
        ),
      ),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      matchDateTimeComponents: DateTimeComponents.time,
    );
  }

  /// Nejbližší čas [hour]:[minute] po [now] ve stejném časovém pásmu. Další den se počítá
  /// podle kalendáře, ne přičtením 24 hodin, aby změna času připomínku neposunula.
  @visibleForTesting
  static tz.TZDateTime nextReminderTime(tz.TZDateTime now, int hour, int minute) {
    final today = tz.TZDateTime(now.location, now.year, now.month, now.day, hour, minute);
    if (today.isAfter(now)) return today;
    return tz.TZDateTime(now.location, now.year, now.month, now.day + 1, hour, minute);
  }

  static String _getRandomMessage() {
    return _messages[Random().nextInt(_messages.length)];
  }
}
