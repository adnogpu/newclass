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

  testWidgets(
    'briefings default off, times edit separately and denied permission does not opt in',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      const activity = MethodChannel('newclass/native');
      var granted = false;
      final values = <String, dynamic>{
        'minutes': 10,
        'thresholds': [30, 15, 8],
        'canNotify': true,
      };
      messenger.setMockMethodCallHandler(activity, (call) async => granted);
      messenger.setMockMethodCallHandler(backgroundChannel, (call) async {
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
      Future<void> tap(String text) async {
        final target = find.text(text);
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      expect(find.text('07:00 ›'), findsOneWidget);
      expect(find.text('21:00 ›'), findsOneWidget);
      await tap('早间简报时间');
      tester
          .state<NavigatorState>(find.byType(Navigator))
          .pop(const TimeOfDay(hour: 0, minute: 15));
      await tester.pumpAndSettle();
      expect(values['morningMinute'], 15);
      expect(values['eveningMinute'], isNull);
      expect(values['morningBriefing'], isNull);
      await tap('早间简报');
      expect(find.textContaining('未获得通知权限'), findsOneWidget);
      expect(values['morningBriefing'], isNull);
      granted = true;
      await tap('晚间简报');
      expect(values['eveningBriefing'], isTrue);
      expect(values['morningBriefing'], isNull);
      values['channelSilent'] = false;
      await tap('早间简报');
      expect(values['morningBriefing'], isTrue);
      expect(find.textContaining('提醒已暂停'), findsOneWidget);
      await tap('晚间简报');
      expect(values['eveningBriefing'], isFalse);
      expect(values['morningBriefing'], isTrue);
    },
  );
}
