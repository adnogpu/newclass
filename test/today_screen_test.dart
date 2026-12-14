import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/core/widgets/widget_data.dart';
import 'package:newclass/data/schedule_service.dart';
import 'package:newclass/features/schedule/schedule_screen.dart';
import 'package:newclass/features/schedule/schedule_tools.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

void main() {
  late DateTime now;
  const sunday = Course(
    name: '数学',
    day: 7,
    sections: [1, 2],
    weeks: [1],
    timeRange: '08:00-09:40',
    note: '带计算器',
    colorValue: 0xffef6c00,
  );
  const monday = Course(
    name: '数学',
    day: 1,
    sections: [1, 2],
    weeks: [2],
    timeRange: '08:30-10:00',
  );
  Future<void> pumpSchedule(
    WidgetTester tester,
    List<Course>? courses, {
    bool today = true,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore(
      await SharedPreferences.getInstance(),
      FakeCredentialStore(),
    );
    if (courses != null) {
      await store.saveSchedule(
        ScheduleData(
          semester: '2026-2027-1',
          timeModeId: 'test',
          weekdays: ScheduleData.weekdayNames,
          slots: const [],
          courses: courses,
          notes: const [],
          fetchedAt: now,
        ),
      );
      await store.setSemesterStart(DateTime(2026, 12, 7));
    }
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: store),
          Provider.value(
            value: ScheduleService(
              store: store,
              widgets: WidgetPublisher(enabled: false),
            ),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: ScheduleScreen(showToday: today, now: () => now),
          ),
        ),
      ),
    );
  }

  testWidgets(
    'minute boundary, resume and realigned timer update the same lesson',
    (tester) async {
      now = DateTime(2026, 12, 13, 7, 59, 59, 500);
      await pumpSchedule(tester, [sunday, monday]);
      expect(find.text('距上课还有 1 分钟'), findsOneWidget);
      expect(find.text('数学'), findsOneWidget);
      expect(find.text('带计算器'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      await tester.pump(const Duration(milliseconds: 499));
      expect(find.text('距上课还有 1 分钟'), findsOneWidget);
      now = DateTime(2026, 12, 13, 8);
      await tester.pump(const Duration(milliseconds: 1));
      expect(find.text('距下课还有 1 小时 40 分钟'), findsOneWidget);
      final indicator = find.byType(LinearProgressIndicator);
      expect(tester.widget<LinearProgressIndicator>(indicator).value, 0);
      expect(
        tester.widget<LinearProgressIndicator>(indicator).color,
        scheduleCourseColors(sunday, dark: false).ink,
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      now = DateTime(2026, 12, 13, 8, 50, 58);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(tester.widget<LinearProgressIndicator>(indicator).value, .5);
      expect(find.text('距下课还有 50 分钟'), findsOneWidget);
      now = DateTime(2026, 12, 13, 8, 51);
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('距下课还有 49 分钟'), findsOneWidget);
      now = DateTime(2026, 12, 13, 9, 40);
      await tester.pump(const Duration(minutes: 1));
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.text('今日回顾'), findsOneWidget);
      expect(find.text('明日课表'), findsOneWidget);
      expect(find.text('明天有早八'), findsOneWidget);
    },
  );

  testWidgets(
    'review and Monday preview open the correct week for identical names',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 740));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      now = DateTime(2026, 12, 13, 23, 59, 59);
      await pumpSchedule(tester, [sunday, monday]);
      await tester.pumpAndSettle();
      expect(find.text('数学'), findsOneWidget);
      expect(find.text('明日 · 数学'), findsOneWidget);
      for (final (label, week) in [('数学', 1), ('明日 · 数学', 2)]) {
        final title = find.text(label);
        await tester.ensureVisible(title);
        await tester.pumpAndSettle();
        await tester.tap(title);
        await tester.pumpAndSettle();
        expect(
          tester.widget<CourseActions>(find.byType(CourseActions)).week,
          week,
        );
        await tester.tap(find.byType(CloseButton));
        await tester.pumpAndSettle();
      }
      now = DateTime(2026, 12, 14);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('12月14日 周一 · 第 2 周'), findsOneWidget);
      expect(find.text('数学'), findsOneWidget);
      expect(find.text('明日 · 数学'), findsNothing);
      expect(find.text('今日回顾'), findsNothing);
    },
  );

  testWidgets(
    'rest day points past an empty tomorrow, and stops at semester end',
    (tester) async {
      now = DateTime(2026, 12, 11);
      await pumpSchedule(tester, [monday]);
      expect(find.text('今天没有课程'), findsOneWidget);
      expect(find.text('明天没有课程'), findsOneWidget);
      expect(find.text('下次有课 · 12月14日 周一'), findsOneWidget);
      now = DateTime(2026, 12, 21);
      await tester.pump(const Duration(minutes: 1));
      expect(find.text('本学期已结束'), findsOneWidget);
      expect(find.text('数学'), findsNothing);
      expect(find.text('明日课表'), findsNothing);
      expect(find.text('12月21日 周一'), findsOneWidget);
    },
  );

  testWidgets(
    'missing times keep today first and avoid false early or finished claims',
    (tester) async {
      now = DateTime(2026, 12, 13, 22);
      await pumpSchedule(tester, [
        sunday.copyWith(timeRange: ''),
        monday.copyWith(timeRange: ''),
      ]);
      expect(find.text('早八时间待确认'), findsOneWidget);
      expect(find.text('今日回顾'), findsNothing);
      expect(find.text('今日课程已全部结束'), findsNothing);
      expect(find.textContaining('距上课'), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(
        tester.getTopLeft(find.text('数学')).dy,
        lessThan(tester.getTopLeft(find.text('明日课表')).dy),
      );
    },
  );

  for (final today in [true, false]) {
    testWidgets('schedule tools available before sync (today: $today)', (
      tester,
    ) async {
      now = DateTime(2026, 12, 14);
      await pumpSchedule(tester, null, today: today);
      expect(find.byTooltip('课表工具'), findsOneWidget);
      expect(find.byTooltip('同步课表'), findsOneWidget);
      expect(find.text('尚未同步课表'), findsOneWidget);
      expect(find.text('今天没有课程'), findsNothing);
    });
  }
}
