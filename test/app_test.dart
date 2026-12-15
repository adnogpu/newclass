import 'dart:async';

import 'package:flutter/rendering.dart'
    show RenderAnimatedOpacity, RenderOpacity;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/app.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/core/widgets/widget_data.dart';
import 'package:newclass/data/electricity_api.dart';
import 'package:newclass/data/electricity_service.dart';
import 'package:newclass/data/schedule_service.dart';
import 'package:newclass/features/calendar/campus_calendar.dart';
import 'package:newclass/features/campus/campus_screen.dart';
import 'package:newclass/features/schedule/home_layout.dart';
import 'package:newclass/features/schedule/insights.dart';
import 'package:newclass/features/tasks/tasks.dart';
import 'package:newclass/features/schedule/schedule_screen.dart';
import 'package:newclass/features/settings/settings_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

const _nativeChannel = MethodChannel('newclass/native');
const _mainLabels = {
  'today': '今日课表',
  'week': '课表',
  'campus': '校园',
  'settings': '设置',
};

Finder _mainTab(String name) => find.byKey(ValueKey('main-$name'));
Finder _campusTab(String name) => find.byKey(ValueKey('campus-$name'));
final _mainIndicator = find.byKey(const ValueKey('main-indicator'));

void _expectMainSelected(WidgetTester tester, String name) {
  for (final MapEntry(key: tab, value: label) in _mainLabels.entries) {
    expect(
      tester.getSemantics(_mainTab(tab)),
      isSemantics(
        label: label,
        hasSelectedState: true,
        isSelected: tab == name,
      ),
      reason: tab,
    );
  }
}

double _indicatorX(WidgetTester tester) {
  expect(_mainIndicator, findsOneWidget);
  return tester.getCenter(_mainIndicator).dx;
}

void _expectIndicatorAt(WidgetTester tester, String name) {
  expect(
    _indicatorX(tester),
    closeTo(tester.getCenter(_mainTab(name)).dx, 0.5),
  );
}

double _pageOpacity(WidgetTester tester, Finder page) {
  // Include the transition around the page and any enclosing route opacity.
  var opacity = 1.0;
  for (
    var parent = tester.renderObject(page).parent;
    parent != null;
    parent = parent.parent
  ) {
    opacity *= switch (parent) {
      RenderAnimatedOpacity(:final opacity) => opacity.value,
      RenderOpacity(:final opacity) => opacity,
      _ => 1.0,
    };
  }
  return opacity;
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

class _PendingScheduleService extends ScheduleService {
  _PendingScheduleService({required super.store, required super.widgets});

  final response = Completer<ScheduleData>();
  int beginCount = 0;
  int syncCount = 0;

  @override
  Future<void> begin() async {
    beginCount++;
  }

  @override
  Future<ScheduleData?> trySilentSync() async {
    syncCount++;
    final data = await response.future;
    await store.saveSchedule(data);
    return data;
  }
}

Future<SettingsStore> _pumpApp(
  WidgetTester tester, {
  bool configured = false,
  ScheduleService Function(SettingsStore, WidgetPublisher)?
  createScheduleService,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final store = SettingsStore(prefs, FakeCredentialStore());
  await store.load();
  if (configured) {
    await store.saveSetup(
      account: 'testuser',
      password: 'secret',
      roomNo: '2620',
    );
  }
  final widgets = WidgetPublisher(enabled: false);
  final electricityApi = ElectricityApi(
    client: MockClient((_) async => http.Response('unavailable', 500)),
    baseUrl: 'https://example.test/epay/wxpage/wanxiao',
  );
  addTearDown(electricityApi.close);
  await tester.pumpWidget(
    NewClassApp(
      store: store,
      electricityService: ElectricityService(
        api: electricityApi,
        store: store,
        widgets: widgets,
      ),
      scheduleService:
          createScheduleService?.call(store, widgets) ??
          ScheduleService(store: store, widgets: widgets),
      widgets: widgets,
      enablePlatformServices: false,
    ),
  );
  await tester.pumpAndSettle();
  return store;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('first launch asks for credentials and then opens the shell', (
    tester,
  ) async {
    final store = await _pumpApp(tester);

    expect(find.text('开始使用'), findsOneWidget);
    for (final tab in _mainLabels.keys) {
      expect(_mainTab(tab), findsNothing);
    }

    final fields = find.byType(TextField);
    expect(fields, findsNWidgets(3));
    await tester.enterText(fields.at(0), 'testuser');
    await tester.enterText(fields.at(1), 'secret');
    await tester.enterText(fields.at(2), '2620');
    await tester.pump();

    await _tap(tester, find.text('开始使用'));

    expect(store.isConfigured, isTrue);
    _expectMainSelected(tester, 'today');
    for (final name in ['week', 'settings', 'campus']) {
      await _tap(tester, _mainTab(name));
      _expectMainSelected(tester, name);
    }
    for (final name in ['overview', 'electricity', 'identity', 'pickup']) {
      expect(_campusTab(name), findsOneWidget);
    }
    await _tap(tester, _campusTab('pickup'));
    expect(find.text('订单号'), findsOneWidget);
    expect(find.text('查询').hitTestable(), findsOneWidget);
  });

  testWidgets('hidden cards stay reachable before the first school sync', (
    tester,
  ) async {
    final original = homeLayout.value;
    addTearDown(() => homeLayout.value = original);
    homeLayout.value = HomeLayout(hidden: HomeModule.values.toSet());
    await _pumpApp(tester, configured: true);
    expect(find.text('选择主页内容'), findsOneWidget);
    for (final (title, page) in [
      ('作业与待办', TasksPage),
      ('课表变动', ChangesPage),
      ('校历与倒计时', CalendarPage),
      ('自定义今日主页', HomeLayoutPage),
    ]) {
      await _tap(tester, find.byTooltip('课表工具'));
      await _tap(tester, find.text(title));
      expect(find.byType(page), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
    await _tap(tester, find.text('选择主页内容'));
    await _tap(tester, find.text('恢复默认'));
    await _tap(tester, find.text('保存'));
    expect(find.byType(TasksCard), findsOneWidget);
    expect(find.byType(CalendarCard), findsOneWidget);
    expect(find.text('尚未同步课表'), findsOneWidget);
    expect(find.byKey(const ValueKey('home-pickup')), findsNothing);
  });

  testWidgets('bottom indicator slides while the campus page enters once', (
    tester,
  ) async {
    await _pumpApp(tester, configured: true);
    final campus = find.byType(CampusScreen);
    final destinationX = tester.getCenter(_mainTab('campus')).dx;
    _expectIndicatorAt(tester, 'today');
    final startX = _indicatorX(tester);
    final indicatorElement = tester.element(_mainIndicator);

    await tester.tap(_mainTab('campus'));
    await tester.pump();
    _expectMainSelected(tester, 'campus');
    expect(_indicatorX(tester), closeTo(startX, 0.5));
    final startPosition = tester.getTopLeft(campus);
    final startOpacity = _pageOpacity(tester, campus);

    await tester.pump(const Duration(milliseconds: 80));
    expect(
      _indicatorX(tester),
      allOf(greaterThan(startX), lessThan(destinationX)),
    );
    final middlePosition = tester.getTopLeft(campus);
    final middleOpacity = _pageOpacity(tester, campus);
    expect(middleOpacity, allOf(greaterThan(startOpacity), lessThan(1.0)));

    await tester.pump(const Duration(milliseconds: 200));
    _expectIndicatorAt(tester, 'campus');
    expect(tester.element(_mainIndicator), same(indicatorElement));
    final endPosition = tester.getTopLeft(campus);
    final startDistance = (startPosition - endPosition).distance;
    expect(startDistance, greaterThan(0.5));
    expect((middlePosition - endPosition).distance, lessThan(startDistance));
    expect(_pageOpacity(tester, campus), 1.0);

    final campusState = tester.state(campus);
    await tester.tap(_mainTab('campus'));
    await tester.pump();
    expect(tester.getTopLeft(campus), endPosition);
    expect(_pageOpacity(tester, campus), 1.0);
    await _tap(tester, _mainTab('settings'));
    await _tap(tester, _mainTab('campus'));
    expect(tester.state(campus), same(campusState));
  });

  testWidgets('rapid bottom tab taps settle on the last destination', (
    tester,
  ) async {
    await _pumpApp(tester, configured: true);
    await tester.tap(_mainTab('campus'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));

    for (final name in ['settings', 'week']) {
      final currentX = _indicatorX(tester);
      await tester.tap(_mainTab(name));
      await tester.pump();
      expect(_indicatorX(tester), closeTo(currentX, 0.5), reason: name);
      _expectMainSelected(tester, name);
      await tester.pump(const Duration(milliseconds: 60));
    }

    await tester.pump(const Duration(milliseconds: 240));
    _expectIndicatorAt(tester, 'week');
    _expectMainSelected(tester, 'week');
    expect(
      tester.widget<ScheduleScreen>(find.byType(ScheduleScreen)).showToday,
      isFalse,
    );
    expect(find.byType(CampusScreen), findsNothing);
    expect(find.byType(SettingsScreen), findsNothing);
  });

  testWidgets('disabled animations complete navigation on the first frame', (
    tester,
  ) async {
    final dispatcher = tester.binding.platformDispatcher;
    dispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      disableAnimations: true,
    );
    addTearDown(dispatcher.clearAccessibilityFeaturesTestValue);
    await _pumpApp(tester, configured: true);
    expect(
      MediaQuery.disableAnimationsOf(tester.element(_mainTab('today'))),
      isTrue,
    );

    final campus = find.byType(CampusScreen);
    await tester.tap(_mainTab('campus'));
    await tester.pump();
    _expectIndicatorAt(tester, 'campus');
    _expectMainSelected(tester, 'campus');
    final firstFrame = tester.getTopLeft(campus);
    expect(_pageOpacity(tester, campus), 1.0);

    await tester.pump(const Duration(milliseconds: 280));
    _expectIndicatorAt(tester, 'campus');
    expect(tester.getTopLeft(campus), firstFrame);
    expect(_pageOpacity(tester, campus), 1.0);
  });

  testWidgets('today and week share an in-flight schedule sync', (
    tester,
  ) async {
    late _PendingScheduleService schedule;
    await _pumpApp(
      tester,
      configured: true,
      createScheduleService: (store, widgets) =>
          schedule = _PendingScheduleService(store: store, widgets: widgets),
    );

    final sync = find.byTooltip('同步课表');
    final spinner = find.byType(CircularProgressIndicator);
    await tester.tap(sync);
    await tester.pump();
    expect(spinner, findsOneWidget);
    expect(schedule.beginCount, 1);
    expect(schedule.syncCount, 1);

    await tester.tap(_mainTab('week'));
    await tester.pump();
    expect(find.text('我的课表'), findsOneWidget);
    expect(spinner, findsOneWidget);
    expect(sync, findsNothing);
    expect(schedule.beginCount, 1);
    expect(schedule.syncCount, 1);

    final now = DateTime.now();
    const courseName = '同步测试课程';
    schedule.response.complete(
      ScheduleData(
        semester: 'test',
        timeModeId: 'test',
        weekdays: ScheduleData.weekdayNames,
        slots: const [],
        courses: [
          Course(
            name: courseName,
            day: now.weekday,
            sections: const [1, 2],
            weeks: const [1],
            timeRange: '08:00-09:40',
          ),
        ],
        notes: const [],
        fetchedAt: now,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('第 1 周'), findsOneWidget);
    expect(find.text(courseName), findsOneWidget);
    expect(spinner, findsNothing);
    expect(sync, findsOneWidget);

    await _tap(tester, _mainTab('today'));
    expect(find.text('1 节课'), findsOneWidget);
    expect(find.text(courseName), findsOneWidget);
    expect(sync, findsOneWidget);
    expect(schedule.beginCount, 1);
    expect(schedule.syncCount, 1);
  });

  for (final (description, result) in [
    ('opens both shortcuts on success', true),
    ('shows feedback when the app cannot be opened', false),
    ('shows feedback when the native method is unavailable', null),
  ]) {
    testWidgets('campus identity $description', (tester) async {
      final calls = <MethodCall>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(_nativeChannel, (call) async {
        if (call.method != 'openCampusIdentity') return null;
        calls.add(call);
        if (result == null) throw MissingPluginException();
        return result;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(_nativeChannel, null),
      );

      await _pumpApp(tester, configured: true);
      await _tap(tester, _mainTab('campus'));
      await _tap(tester, _campusTab('identity'));

      final targets = result == true ? ['pinduoduo', 'taobao'] : ['pinduoduo'];
      for (final target in targets) {
        await _tap(tester, find.byKey(ValueKey('identity-$target')));
        expect(
          find.byType(SnackBar),
          result == true ? findsNothing : findsOneWidget,
        );
      }
      expect(calls.map((call) => call.arguments), [
        for (final target in targets) {'target': target},
      ]);
    });
  }
}
