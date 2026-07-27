import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'calendar/calendar_service.dart';
import 'calendar/mirror_service.dart';
import 'data/backup_service.dart';
import 'data/database.dart';
import 'sync/sync_service.dart';

final databaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase();
  ref.onDispose(db.close);
  return db;
});

final calendarServiceProvider =
    Provider<CalendarService>((ref) => CalendarService());

final mirrorServiceProvider = Provider<MirrorService>(
  (ref) => MirrorService(
    ref.watch(databaseProvider),
    ref.watch(calendarServiceProvider),
  ),
);

final backupServiceProvider =
    Provider<BackupService>((ref) => BackupService(ref.watch(databaseProvider)));

final listsProvider = StreamProvider<List<TaskList>>(
  (ref) => ref.watch(databaseProvider).watchLists(),
);

final tasksProvider = StreamProvider<List<Task>>(
  (ref) => ref.watch(databaseProvider).watchTasks(),
);

final taskProvider = StreamProvider.family<Task?, String>(
  (ref, id) => ref.watch(databaseProvider).watchTask(id),
);

final settingsProvider = StreamProvider<Map<String, String>>(
  (ref) => ref.watch(databaseProvider).watchSettings(),
);

/// Ligado por padrao: concluir a tarefa tira o evento do calendario.
final deleteEventOnCompleteProvider = Provider<bool>((ref) {
  final settings = ref.watch(settingsProvider).value ?? const {};
  return settings[SettingKeys.deleteEventOnComplete] != 'false';
});

final defaultCalendarIdProvider = Provider<String?>((ref) {
  final settings = ref.watch(settingsProvider).value ?? const {};
  return settings[SettingKeys.defaultCalendarId];
});

final calendarPermissionProvider = FutureProvider<bool>(
  (ref) => ref.watch(calendarServiceProvider).hasPermissions(),
);

final syncServiceProvider = Provider<SyncService>(
  (ref) => SyncService(
    ref.watch(databaseProvider),
    ref.watch(calendarServiceProvider),
    ref.watch(mirrorServiceProvider),
  ),
);

/// Desligado por padrao: so liga depois que o usuario criar o calendario
/// dedicado e escolher ele em Ajustes.
final syncEnabledProvider = Provider<bool>((ref) {
  final settings = ref.watch(settingsProvider).value ?? const {};
  return settings[SettingKeys.syncEnabled] == 'true';
});

final syncCalendarIdProvider = Provider<String?>((ref) {
  final settings = ref.watch(settingsProvider).value ?? const {};
  return settings[SettingKeys.syncCalendarId];
});

/// So os calendarios em que da para gravar. Lista vazia quando falta permissao.
final writableCalendarsProvider = FutureProvider<List<DeviceCalendar>>((ref) async {
  final calendar = ref.watch(calendarServiceProvider);
  if (!await calendar.hasPermissions()) return const [];
  return calendar.writableCalendars();
});
