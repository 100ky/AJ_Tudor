import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/config/config_providers.dart';
import 'notification_service.dart';

final notificationSyncProvider = Provider<void>((ref) {
  final enabled = ref.watch(remindersEnabledProvider);
  final annoying = ref.watch(annoyingModeProvider);
  final time = ref.watch(reminderTimeProvider);

  // Re-schedule notifications whenever config changes
  NotificationService.scheduleDailyReminders(
    enabled: enabled,
    annoyingMode: annoying,
    timeStr: time,
  );
});

/// Žádost o povolení posílat notifikace ([NotificationService.requestPermission]).
final notificationPermissionProvider =
    Provider<Future<bool> Function()>((ref) => NotificationService.requestPermission);
