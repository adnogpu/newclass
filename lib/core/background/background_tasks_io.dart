import 'dart:io';
import 'dart:ui';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import '../../data/electricity_api.dart';
import '../../data/electricity_service.dart';
import '../../data/pickup_watch.dart';
import '../../data/schedule_api.dart';
import '../storage/settings_store.dart';
import '../widgets/widget_data.dart';

const _backgroundTaskName = 'electricity-refresh';
const _backgroundTaskUniqueName = 'newclass.electricity.periodic';

@pragma('vm:entry-point')
void backgroundCallbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    DartPluginRegistrant.ensureInitialized();
    try {
      if (task == PickupWatch.taskName) {
        await PickupWatch.run();
      } else if (task == _backgroundTaskName) {
        await _refreshWidgets();
      }
    } catch (_) {
      // Keep the previous cache on any failure.
    }
    return true;
  });
}

Future<void> _refreshWidgets() async {
  final prefs = await SharedPreferences.getInstance();
  final widgets = WidgetPublisher();
  final store = SettingsStore(prefs, SecureCredentialStore(), widgets: widgets);
  await store.load();
  try {
    await _refreshScheduleIfDue(store, widgets);
    if (!store.hasValidRoom) return;
    final api = ElectricityApi();
    try {
      await ElectricityService(
        api: api,
        store: store,
        widgets: widgets,
      ).refresh();
    } finally {
      api.close();
    }
  } finally {
    store.dispose();
  }
}

Future<void> _refreshScheduleIfDue(
  SettingsStore store,
  WidgetPublisher widgets,
) async {
  if (!store.isConfigured ||
      !SettingsStore.scheduleAutoSyncDue(
        now: DateTime.now(),
        fetchedAt: store.originalSchedule?.fetchedAt,
        lastAttempt: store.scheduleAutoSyncAttempt,
      )) {
    return;
  }
  final revision = store.revision;
  final api = ScheduleApi();
  try {
    final cookies = await store.readScheduleCookies();
    if (cookies == null || cookies.isEmpty) return;
    api.importCookiesJson(cookies);
    final data = await api.fetchSchedule();
    await store.saveSchedule(
      data,
      expectedRevision: revision,
      cookies: api.exportCookiesJson(),
    );
  } catch (_) {
    // A foreground refresh can renew an expired session.
    await widgets.setError(schedule: true, failed: true);
  } finally {
    api.close();
  }
}

Future<void> initBackgroundRefresh() async {
  if (!Platform.isAndroid) return;
  await Workmanager().initialize(backgroundCallbackDispatcher);
  await Workmanager().registerPeriodicTask(
    _backgroundTaskUniqueName,
    _backgroundTaskName,
    frequency: const Duration(hours: 3),
    constraints: Constraints(networkType: NetworkType.connected),
    existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
  );
}
