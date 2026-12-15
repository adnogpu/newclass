import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:campus_bridge/campus_bridge.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import '../../data/electricity_api.dart';
import '../../data/electricity_service.dart';
import '../../data/pickup_watch.dart';
import '../../data/schedule_api.dart';
import '../../features/weather/weather_service.dart';
import '../storage/settings_store.dart';
import '../schedule/sync_window.dart';
import '../widgets/widget_data.dart';
import 'background_diagnostics.dart';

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
  final weather = refreshWeatherIfNeeded().catchError((_) {});
  final prefs = await SharedPreferences.getInstance();
  final store = SettingsStore(
    prefs,
    SecureCredentialStore(),
    widgets: WidgetPublisher(),
  );
  try {
    await store.load();
    await runBackgroundRefresh(store);
  } finally {
    store.dispose();
    await weather;
  }
}

// ElectricityService normally marks failures immediately. Here defer that
// notification until the journal confirms the same room is still selected.
class _WorkerWidgets extends WidgetPublisher {
  _WorkerWidgets(bool enabled) : super(enabled: enabled);

  @override
  Future<void> setError({required bool schedule, required bool failed}) async {
    if (!failed) await super.setError(schedule: schedule, failed: false);
  }
}

RefreshOutcome _failure(Object error) => switch (error) {
  ScheduleSessionExpiredException() ||
  LoginException() => RefreshOutcome.expired,
  TimeoutException() ||
  SocketException() ||
  ElectricityNetworkException() ||
  ScheduleNetworkException() => RefreshOutcome.network,
  AmbiguousRoomException() => RefreshOutcome.ambiguousRoom,
  ElectricityException() || ScheduleException() => RefreshOutcome.service,
  _ => RefreshOutcome.localFailure,
};

/// Runs for both the periodic worker and the electricity widget's one-off work.
Future<void> runBackgroundRefresh(
  SettingsStore store, {
  DateTime Function() clock = DateTime.now,
  ScheduleApi Function() scheduleApi = ScheduleApi.new,
  ElectricityApi Function() electricityApi = ElectricityApi.new,
}) async {
  final journal = RefreshJournal(store, clock());
  await _refreshScheduleIfDue(store, journal, scheduleApi, clock);
  if (!store.hasValidRoom) {
    await journal.record(schedule: false, outcome: RefreshOutcome.unconfigured);
    return;
  }
  final attempt = DateTime.now();
  await journal.record(
    schedule: false,
    outcome: RefreshOutcome.started,
    attemptedAt: attempt,
  );
  ElectricityApi? api;
  try {
    api = electricityApi();
    final balance = await ElectricityService(
      api: api,
      store: store,
      widgets: _WorkerWidgets(store.widgets?.enabled == true),
    ).refresh();
    await journal.record(
      schedule: false,
      outcome: RefreshOutcome.success,
      attemptedAt: attempt,
      succeededAt: balance.fetchedAt,
    );
  } catch (error) {
    await journal.record(
      schedule: false,
      outcome: _failure(error),
      attemptedAt: attempt,
      onCurrentFailure: () async =>
          store.widgets?.setError(schedule: false, failed: true),
    );
  } finally {
    api?.close();
  }
}

Future<void> _refreshScheduleIfDue(
  SettingsStore store,
  RefreshJournal journal,
  ScheduleApi Function() createApi,
  DateTime Function() clock,
) async {
  ScheduleApi? api;
  DateTime? attempt;
  try {
    if (!store.isConfigured) {
      await journal.record(
        schedule: true,
        outcome: RefreshOutcome.unconfigured,
      );
      return;
    }
    final checked = clock();
    if (ScheduleWindow.paused(checked)) {
      await journal.record(schedule: true, outcome: RefreshOutcome.nightPause);
      return;
    }
    if (!SettingsStore.scheduleAutoSyncDue(
      now: checked,
      fetchedAt: store.originalSchedule?.fetchedAt,
      lastAttempt: store.scheduleAutoSyncAttempt,
    )) {
      await journal.record(schedule: true, outcome: RefreshOutcome.notDue);
      return;
    }
    final cookies = await store.readScheduleCookies();
    api = createApi();
    api.importCookiesJson(cookies ?? '');
    if (!api.hasCookies) {
      await journal.record(schedule: true, outcome: RefreshOutcome.noSession);
      return;
    }
    final now = clock();
    if (ScheduleWindow.paused(now)) throw const SchedulePausedException();
    if (!await journal.beginSchedule(now)) {
      await journal.record(schedule: true, outcome: RefreshOutcome.notDue);
      return;
    }
    attempt = now;
    final revision = store.revision;
    final data = await api.fetchSchedule();
    await store.saveSchedule(
      data,
      expectedRevision: revision,
      cookies: api.exportCookiesJson(),
    );
    // saveSchedule can silently reject a response older than the latest cache.
    final saved = identical(store.originalSchedule, data);
    await journal.record(
      schedule: true,
      attemptedAt: attempt,
      outcome: saved ? RefreshOutcome.success : RefreshOutcome.superseded,
      succeededAt: saved ? data.fetchedAt : null,
    );
  } on SchedulePausedException {
    await journal.record(
      schedule: true,
      outcome: RefreshOutcome.nightPause,
      attemptedAt: attempt,
    );
  } catch (error) {
    await journal.record(
      schedule: true,
      outcome: _failure(error),
      attemptedAt: attempt,
      onCurrentFailure: () async =>
          store.widgets?.setError(schedule: true, failed: true),
    );
  } finally {
    api?.close();
  }
}

// iOS uses BGAppRefreshTask, registered by Runner. The same handler serves
// the UI isolate and the headless engine created for a cold background launch.
@pragma('vm:entry-point')
void iosBackgroundRefresh() {
  WidgetsFlutterBinding.ensureInitialized();
  unawaited(initIOSBackgroundRefresh());
}

Future<bool>? _refreshing;

Future<bool> _runIOSRefresh(bool periodic) async {
  final pickup = PickupWatch.run().catchError((_) {});
  try {
    if (periodic) {
      await (_refreshing ??= _refreshWidgets()
          .then((_) => true)
          .whenComplete(() => _refreshing = null));
    }
    await pickup;
    return true;
  } catch (_) {
    await pickup;
    return false;
  }
}

Future<void> initIOSBackgroundRefresh() async {
  backgroundChannel.setMethodCallHandler((call) async {
    switch (call.method) {
      case 'resume':
        // app.dart already refreshes weather and the daily schedule on resume.
        return _runIOSRefresh(false);
      case 'refresh':
        return _runIOSRefresh(call.arguments != false);
      default:
        throw MissingPluginException();
    }
  });
  try {
    await backgroundChannel.invokeMethod<bool>('ready');
  } on MissingPluginException {
    // A missing native channel must not block startup or local expiry cleanup.
    await PickupWatch.run().catchError((_) {});
  } on PlatformException {
    await PickupWatch.run().catchError((_) {});
  }
}

Future<void> initBackgroundRefresh() async {
  if (Platform.isIOS) return initIOSBackgroundRefresh();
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
