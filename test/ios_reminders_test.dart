import 'package:campus_bridge/campus_bridge.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/background/background_tasks_io.dart';
import 'package:newclass/core/reminders.dart';
import 'package:newclass/core/startup_permissions.dart';
import 'package:newclass/data/pickup_watch.dart';
import 'package:newclass/features/settings/diagnostics.dart';
import 'package:newclass/features/settings/reminder_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = binding.defaultBinaryMessenger;
  const native = MethodChannel('newclass/native');
  final calls = <MethodCall>[];
  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    SharedPreferences.setMockInitialValues({});
    calls.clear();
    messenger.setMockMethodCallHandler(native, (call) async {
      calls.add(call);
      if (call.method == 'backgroundDiagnostics') {
        return {'backgroundRefresh': true, 'pending': 3, 'permission': true};
      }
      return true;
    });
    messenger.setMockMethodCallHandler(backgroundChannel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'state' => {
          'canNotify': true,
          'morningBriefing': true,
          'briefingPending': true,
          'briefingArmed': false,
          'minutes': 10,
          'thresholds': [30, 15, 8],
        },
        'configure' => call.arguments,
        _ => true,
      };
    });
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    backgroundChannel.setMethodCallHandler(null);
    messenger.setMockMethodCallHandler(native, null);
    messenger.setMockMethodCallHandler(backgroundChannel, null);
  });

  test(
    'iOS startup does not prompt and explicit pickup uses silent API',
    () async {
      await StartupPermissions.requestOnce();
      expect(calls, isEmpty);
      expect(await Reminders.enablePickup(), isTrue);
      expect(calls.map((c) => c.method), [
        'requestNotifications',
        'state',
        'configure',
      ]);
      expect(calls.last.arguments, {'pickup': true});
      expect(await Reminders.notifyPickup(), isTrue);
      expect(calls.last.method, 'pickup');
      expect(calls.last.arguments, isNull);
    },
  );

  test('missing iOS bridge degrades without breaking initialization', () async {
    messenger.setMockMethodCallHandler(backgroundChannel, null);
    await initIOSBackgroundRefresh();
    expect(await Reminders.state(), isEmpty);
    expect(await Reminders.notifyPickup(), isFalse);
    expect(await Reminders.enablePickup(), isFalse);
  });

  test(
    'iOS wake metadata contains just a timestamp and cancellation clears it',
    () async {
      FlutterSecureStorage.setMockInitialValues({
        'academic_account': 'fixture',
      });
      const watch = PickupWatch();
      final before = DateTime.now();
      try {
        expect(await watch.start('2026121400000037'), isTrue);
        final wake = calls.singleWhere((c) => c.method == 'pickupWake');
        expect(wake.arguments, isA<int>());
        expect(
          wake.arguments as int,
          greaterThanOrEqualTo(
            before.add(PickupWatch.interval).millisecondsSinceEpoch,
          ),
        );
        expect(calls.toString(), isNot(contains('2026121400000037')));
      } finally {
        await PickupWatch.cancelAll();
      }
      expect(calls.last.method, 'pickupWake');
      expect(calls.last.arguments, isNull);
      expect(await watch.active(), isEmpty);
    },
  );

  testWidgets(
    'iOS shows reminders without Android live notifications or alarms',
    (tester) async {
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: ReminderPreferences()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('静音提醒'));
      await tester.pumpAndSettle();
      expect(find.text('上课提醒'), findsOneWidget);
      expect(find.text('实时课程通知'), findsNothing);
      expect(find.textContaining('精确闹钟'), findsNothing);
      expect(find.textContaining('最近 60 条'), findsOneWidget);
      expect(find.text('早间简报'), findsOneWidget);
      expect(find.text('试发静音简报'), findsNothing);
      expect(find.textContaining('待补发'), findsNothing);
      expect(find.textContaining('排程失败'), findsNothing);
      expect(find.textContaining('修改时间不会开启提醒'), findsNothing);
    },
  );

  testWidgets('iOS diagnostics report native scheduling, no WorkManager', (
    tester,
  ) async {
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await tester.pumpWidget(const MaterialApp(home: DiagnosticsPage()));
    await tester.pumpAndSettle();
    expect(find.text('3 条'), findsOneWidget);
    expect(find.text('后台 App 刷新'), findsWidgets);
    expect(find.textContaining('WorkManager'), findsNothing);
    expect(calls.any((call) => call.method == 'requestNotifications'), isFalse);
  });
}
