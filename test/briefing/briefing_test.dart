import 'package:campus_bridge/campus_bridge.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/electricity_balance.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/features/briefing/briefing.dart';
import 'package:newclass/features/calendar/campus_calendar.dart';
import 'package:newclass/features/settings/reminder_preferences.dart';
import 'package:newclass/features/tasks/task_model.dart';
import 'package:newclass/features/tasks/task_store.dart';
import 'package:newclass/features/weather/weather_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../fakes.dart';
import '../weather/campus_weather_test.dart' show monday, cache;

void main() {
  testWidgets(
    'single briefing card follows local data, toggles days, and hides expired weather',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 760));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      SharedPreferences.setMockInitialValues({
        WeatherService.cacheKey: cache(monday),
      });
      final store = SettingsStore(
        await SharedPreferences.getInstance(),
        FakeCredentialStore(),
      );
      await store.load();
      await store.saveSetup(
        account: 'student',
        password: 'test',
        roomNo: '1001',
      );
      final tasks = TaskStore.of(store);
      await tasks.ensureLoaded();
      final due = DateTime(2026, 12, 15, 10);
      await tasks.save(tasks.session, TaskItem(title: '提交实验报告', due: due));
      await tasks.save(
        tasks.session,
        TaskItem(title: '未完成', due: monday.subtract(const Duration(hours: 1))),
      );
      await tasks.save(
        tasks.session,
        TaskItem(title: '已完成作业', due: monday, completedAt: monday),
      );
      store.balance = ElectricityBalance(degree: '12.34000', fetchedAt: monday);
      store.semesterStart = monday;
      store.schedule = ScheduleData(
        semester: '2026-2027-1',
        timeModeId: '',
        weekdays: ScheduleData.weekdayNames,
        slots: const [],
        courses: const [
          Course(
            name: '数学',
            day: 1,
            sections: [1],
            weeks: [1],
            room: 'A101',
            timeRange: '08:30-09:15',
          ),
          Course(name: '物理', day: 2, sections: [3], weeks: [1]),
        ],
        notes: const [],
        fetchedAt: monday,
      );
      Future<void> pump(DateTime now) async {
        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: store,
            child: MaterialApp(
              home: Scaffold(
                body: MediaQuery(
                  data: const MediaQueryData(
                    textScaler: TextScaler.linear(1.7),
                  ),
                  child: SingleChildScrollView(
                    child: BriefingCard(now: now, active: true),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await pump(monday);
      expect(find.textContaining('08:30 数学 A101'), findsOneWidget);
      expect(find.textContaining('记得带伞'), findsOneWidget);
      expect(find.textContaining('电量缓存 12.34 度'), findsOneWidget);
      expect(find.textContaining('1 项已逾期'), findsOneWidget);
      expect(find.textContaining('提交实验报告'), findsNothing);
      expect(find.textContaining('已完成作业'), findsNothing);
      expect(
        find.textContaining(campusCalendar.events(monday).first.label),
        findsOneWidget,
      );
      await tester.tap(find.text('查看明日'));
      await tester.pumpAndSettle();
      expect(find.textContaining('第3节 物理'), findsOneWidget);
      expect(find.textContaining('出门多穿一层'), findsOneWidget);
      expect(find.textContaining('提交实验报告 明天 10:00'), findsOneWidget);
      await tester.tap(find.text('查看今日'));
      await tester.pumpAndSettle();
      await pump(DateTime(2026, 12, 14, 18));
      expect(find.textContaining('第3节 物理'), findsOneWidget);
      expect(find.textContaining('出门多穿一层'), findsNothing);
      await pump(DateTime(2026, 12, 15));
      expect(find.textContaining('今日 · 12月15日'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  group('Android briefing reminders', () {
    const activity = MethodChannel('newclass/native');
    final calls = <MethodCall>[];
    late Map<String, dynamic> values;
    late bool granted;
    late bool sent;

    setUp(() {
      granted = true;
      sent = true;
      calls.clear();
      values = {
        'minutes': 10,
        'thresholds': [30, 15, 8],
        'permission': true,
        'enabled': true,
        'channelEnabled': true,
        'channelSilent': true,
        'canNotify': true,
        'briefingArmed': false,
        'briefingPending': false,
        'briefingNextAt': 0,
      };
    });

    Future<void> open(WidgetTester tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(activity, (call) async {
        calls.add(call);
        return call.method == 'requestNotifications' ? granted : true;
      });
      messenger.setMockMethodCallHandler(backgroundChannel, (call) async {
        calls.add(call);
        if (call.method == 'testBriefing') return sent;
        if (call.method == 'configure') {
          values.addAll(Map<String, dynamic>.from(call.arguments as Map));
        }
        return values;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(activity, null);
        messenger.setMockMethodCallHandler(backgroundChannel, null);
      });
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: ReminderPreferences()),
          ),
        ),
      );
      await tester.tap(find.text('静音提醒'));
      await tester.pumpAndSettle();
      expect(calls.every((c) => c.method == 'state'), isTrue);
      calls.clear();
    }

    Future<void> tap(WidgetTester tester, String text) async {
      final target = find.text(text);
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    testWidgets('times edit separately and denied permission does not opt in', (
      tester,
    ) async {
      granted = false;
      await open(tester);

      expect(find.text('07:00 ›'), findsOneWidget);
      expect(find.text('21:00 ›'), findsOneWidget);
      await tap(tester, '早间简报时间');
      tester
          .state<NavigatorState>(find.byType(Navigator))
          .pop(const TimeOfDay(hour: 0, minute: 15));
      await tester.pumpAndSettle();
      expect(find.textContaining('早间简报未开启'), findsOneWidget);
      expect(find.textContaining('修改时间不会开启提醒'), findsNWidgets(2));
      expect(find.textContaining('简报排程失败'), findsNothing);
      expect(calls.single.arguments, {'morningMinute': 15});
      expect(values['morningMinute'], 15);
      expect(values['eveningMinute'], isNull);
      expect(values['morningBriefing'], isNull);
      await tap(tester, '早间简报');
      expect(find.textContaining('未获得通知权限'), findsOneWidget);
      expect(values['morningBriefing'], isNull);
      granted = true;
      await tap(tester, '晚间简报');
      expect(values['eveningBriefing'], isTrue);
      expect(values['morningBriefing'], isNull);
      values['channelSilent'] = false;
      await tap(tester, '早间简报');
      expect(values['morningBriefing'], isTrue);
      expect(find.textContaining('提醒已暂停'), findsOneWidget);
      await tap(tester, '晚间简报');
      expect(values['eveningBriefing'], isFalse);
      expect(values['morningBriefing'], isTrue);
    });

    testWidgets(
      'state and configure show only armed reminders and pending retries',
      (tester) async {
        final now = DateTime.now();
        final midnight = DateTime(now.year, now.month, now.day + 1);
        values.addAll({
          'eveningBriefing': true,
          'briefingArmed': true,
          'briefingNextAt': midnight.millisecondsSinceEpoch - 1,
        });
        await open(tester);
        expect(find.textContaining('今天 23:59'), findsOneWidget);
        values['briefingNextAt'] = midnight
            .copyWith(hour: 7, minute: 5)
            .millisecondsSinceEpoch;
        values['briefingPending'] = true;
        await tap(tester, '早间简报');
        expect(find.textContaining('明天 07:05'), findsOneWidget);
        expect(find.textContaining('待补发'), findsOneWidget);
        expect(find.textContaining('修改时间不会开启提醒'), findsNothing);
        values['briefingPending'] = false;
        values['briefingArmed'] = false;
        await tap(tester, '晚间简报');
        expect(find.textContaining('排程失败'), findsOneWidget);
        expect(find.textContaining('明天 07:05'), findsNothing);
        expect(find.textContaining('待补发'), findsNothing);
        await tap(tester, '早间简报');
        expect(find.textContaining('排程失败'), findsNothing);
        expect(find.textContaining('下次提醒'), findsNothing);
      },
    );

    testWidgets(
      'returning from settings refreshes paused briefings without sending',
      (tester) async {
        final now = DateTime.now();
        values.addAll({
          'morningBriefing': true,
          'briefingArmed': true,
          'briefingNextAt': DateTime(
            now.year,
            now.month,
            now.day + 1,
            7,
          ).millisecondsSinceEpoch,
          'briefingPending': true,
          'channelEnabled': false,
          'canNotify': false,
        });
        await open(tester);
        expect(find.textContaining('简报已暂停'), findsOneWidget);
        expect(find.textContaining('待补发'), findsOneWidget);
        expect(find.textContaining('下次提醒'), findsNothing);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        values.addAll({
          'channelEnabled': true,
          'canNotify': true,
          'briefingPending': false,
        });
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(calls.map((c) => c.method), ['state']);
        expect(find.textContaining('明天 07:00'), findsOneWidget);
        expect(find.textContaining('待补发'), findsNothing);
        expect(find.textContaining('简报已暂停'), findsNothing);
      },
    );

    testWidgets(
      'silent test works with both slots off and changes no settings',
      (tester) async {
        await open(tester);
        await tap(tester, '试发静音简报');
        expect(calls.map((c) => c.method), [
          'requestNotifications',
          'state',
          'testBriefing',
        ]);
        expect(calls.last.arguments, isNull);
        expect(find.textContaining('已静音试发简报'), findsOneWidget);
        expect(find.textContaining('修改时间不会开启提醒'), findsNWidgets(2));
      },
    );

    testWidgets(
      'permission denial prevents testing and links to app settings',
      (tester) async {
        await open(tester);
        granted = false;
        values['permission'] = false;
        await tap(tester, '试发静音简报');
        expect(calls.map((c) => c.method), ['requestNotifications', 'state']);
        expect(find.textContaining('未获得通知权限'), findsOneWidget);
        await tester.tap(find.byType(SnackBarAction));
        await tester.pumpAndSettle();
        expect(calls.last.method, 'openAppSettings');
      },
    );

    for (final field in [
      'canNotify',
      'enabled',
      'channelEnabled',
      'channelSilent',
    ]) {
      testWidgets('test rechecks $field before sending', (tester) async {
        await open(tester);
        values[field] = false;
        await tap(tester, '试发静音简报');
        expect(calls.map((c) => c.method), ['requestNotifications', 'state']);
        expect(find.byType(SnackBarAction), findsOneWidget);
        if (field == 'channelSilent') {
          expect(find.textContaining('关闭声音和振动'), findsOneWidget);
          await tester.tap(find.byType(SnackBarAction));
          await tester.pumpAndSettle();
          expect(calls.last.method, 'notificationSettings');
        }
      });
    }

    testWidgets('native test failure offers notification settings', (
      tester,
    ) async {
      sent = false;
      await open(tester);
      await tap(tester, '试发静音简报');
      expect(calls.last.method, 'testBriefing');
      expect(find.textContaining('简报试发失败'), findsOneWidget);
      expect(find.byType(SnackBarAction), findsOneWidget);
    });
  });
}
