import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/app.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/electricity_balance.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/schedule/today_agenda.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/core/widgets/widget_data.dart';
import 'package:newclass/data/electricity_api.dart';
import 'package:newclass/data/electricity_service.dart';
import 'package:newclass/data/schedule_service.dart';
import 'package:newclass/desktop/agenda_panel.dart';
import 'package:newclass/desktop/desktop_controller.dart';
import 'package:newclass/desktop/windows_update.dart';
import 'package:newclass/features/study/study_screen.dart';
import 'package:newclass/features/tasks/task_model.dart';
import 'package:newclass/features/tasks/task_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

final _now = DateTime(2026, 11, 18, 9, 47);
final _start = DateTime(2026, 8, 31);
const _channel = MethodChannel('newclass/desktop');
final _output = Platform.environment['NEWCLASS_DESKTOP_CAPTURES'];

ScheduleData _sample() {
  const hours = [
    '08:00-09:35',
    '10:10-11:45',
    '14:00-15:35',
    '15:55-17:30',
    '18:30-20:05',
  ];
  final slots = [
    for (final (i, slot) in ScheduleSlot.fallback.indexed)
      ScheduleSlot(
        label: slot.label,
        sections: slot.sections,
        timeRange: hours[i],
      ),
  ];
  return ScheduleData(
    semester: '2026-2027-1',
    timeModeId: '1',
    weekdays: ScheduleData.weekdayNames,
    slots: slots,
    notes: const [],
    fetchedAt: _now,
    weekCount: 20,
    courses: [
      for (final (day, row, title, room) in const [
        (1, 0, '大学英语', 'A102'),
        (1, 2, '概率论', 'B205'),
        (1, 3, '体育', '田径场'),
        (2, 1, '数据结构', 'B301'),
        (2, 2, '物理实验', '实验楼 302'),
        (2, 4, '选修课', 'C201'),
        (3, 1, '高等数学', 'A203'),
        (3, 3, '计算机网络', 'B506'),
        (4, 0, '大学英语', 'A102'),
        (4, 2, '数据结构', 'B301'),
        (4, 3, '大学物理', 'C101'),
        (5, 1, '高等数学', 'A203'),
        (5, 2, '概率论', 'B205'),
        (6, 0, '课程设计', '实验楼 401'),
      ])
        Course(
          name: title,
          room: room,
          teacher: '陈老师',
          day: day,
          sections: slots[row].sections,
          timeRange: hours[row],
          weeks: List.generate(16, (i) => i + 1),
        ),
    ],
  );
}

Future<void> _fonts() async {
  final env = Platform.environment;
  for (final family in [
    'Roboto',
    'Microsoft YaHei UI',
    'Segoe UI',
    'MaterialIcons',
  ]) {
    final loader = FontLoader(family);
    for (final path
        in family == 'MaterialIcons'
            ? ['${env['REVIEW_FONTS']}/MaterialIcons-Regular.otf']
            : [env['REVIEW_CJK']!, env['REVIEW_CJK_BOLD']!]) {
      loader.addFont(File(path).readAsBytes().then(ByteData.sublistView));
    }
    await loader.load();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  if (_output != null) setUpAll(_fonts);
  test('下一次实际上课日期和课次一致，学期结束后无虚构课程', () {
    final sample = _sample();
    final sunday = TodayAgenda(
      schedule: sample,
      semesterStart: _start,
      now: DateTime(2026, 11, 22),
    );
    expect(sunday.nextClassDate, DateTime(2026, 11, 23));
    expect(sunday.nextClass?.course.name, '大学英语');
    expect(sunday.nextClass?.minutesLeft, isNull);
    expect(
      TodayAgenda(
        schedule: sample,
        semesterStart: _start,
        now: DateTime(2027, 5),
      ).nextClass,
      isNull,
    );
  });

  testWidgets('托盘摘要随分钟刷新，切换账号立即清除上一份课表', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = SettingsStore(prefs, FakeCredentialStore());
    await store.load();
    await store.saveSetup(
      account: 'example',
      password: 'example',
      roomNo: '1234',
    );
    await store.saveSchedule(_sample());
    await store.setSemesterStart(_start);
    var now = _now;
    final controller = DesktopController(prefs, now: () => now)..bind(store);
    final summaries = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      if (call.method == 'status') {
        summaries.add(call.arguments['summary'] as String);
      }
      return null;
    });
    try {
      await controller.connect();
      expect(summaries.single, contains('高等数学'));
      expect(summaries.single, contains('A203'));
      expect(summaries.single, contains('23 分钟后上课'));
      expect(summaries.single, isNot(contains('example')));
      expect(summaries.single, isNot(contains('1234')));
      now = now.add(const Duration(minutes: 1));
      await tester.pump(const Duration(minutes: 1));
      expect(summaries.last, contains('22 分钟后上课'));
      now = DateTime(2026, 11, 22, 21);
      await messenger.handlePlatformMessage(
        _channel.name,
        _channel.codec.encodeMethodCall(const MethodCall('trayHidden')),
        (_) {},
      );
      await tester.pump();
      expect(summaries.last, contains('11月23日'));
      final hiddenTicks = controller.minute.value;
      final beforeMidnight = summaries.length;
      now = DateTime(2026, 11, 22, 23, 59);
      await tester.pump(const Duration(hours: 2, minutes: 59));
      expect(summaries.length, beforeMidnight);
      now = DateTime(2026, 11, 23);
      await tester.pump(const Duration(minutes: 1));
      expect(summaries.last, contains('480 分钟后上课'));
      expect(controller.minute.value, hiddenTicks);
      await store.updateAccount('other');
      await tester.pump();
      expect(summaries.last, 'NewClass');
    } finally {
      controller.dispose();
      store.dispose();
      messenger.setMockMethodCallHandler(_channel, null);
    }
  });

  testWidgets('小窗启动延迟构建主课表，隐藏暂停重绘，恢复后刷新并定位课程', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      _channel,
      (call) async => call.method == 'ready' ? true : null,
    );
    Future<void> notify(String method) async {
      await messenger.handlePlatformMessage(
        _channel.name,
        _channel.codec.encodeMethodCall(MethodCall(method)),
        (_) {},
      );
      await tester.pump();
    }

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 150);
    addTearDown(() {
      messenger.setMockMethodCallHandler(_channel, null);
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = SettingsStore(prefs, FakeCredentialStore());
    await store.load();
    await store.saveSetup(
      account: 'example',
      password: 'example',
      roomNo: '1234',
    );
    await store.saveSchedule(_sample());
    await store.setSemesterStart(_start);
    var now = _now;
    final desktop = DesktopController(prefs, now: () => now, startMini: true);
    final widgets = WidgetPublisher(enabled: false);
    await tester.pumpWidget(
      NewClassApp(
        store: store,
        desktop: desktop,
        widgets: widgets,
        now: () => now,
        enablePlatformServices: false,
        electricityService: ElectricityService(
          api: ElectricityApi(client: MockClient((_) async => fail('禁止联网'))),
          store: store,
          widgets: widgets,
        ),
        scheduleService: ScheduleService(store: store, widgets: widgets),
      ),
    );
    await desktop.connect();
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('week-days'), skipOffstage: false),
      findsNothing,
    );
    expect(find.text('距上课 23 分钟'), findsOneWidget);
    now = now.add(const Duration(minutes: 1));
    await tester.pump(const Duration(minutes: 1));
    expect(find.text('距上课 22 分钟'), findsOneWidget);
    await notify('trayHidden');
    final ticks = desktop.minute.value;
    now = now.add(const Duration(minutes: 1));
    await tester.pump(const Duration(minutes: 1));
    expect(desktop.minute.value, ticks);
    await notify('trayShown');
    expect(find.text('距上课 21 分钟'), findsOneWidget);
    await tester.tap(find.text('高等数学'));
    tester.view.physicalSize = const Size(1280, 800);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('week-days')), findsOneWidget);
    expect(find.text('添加作业'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    store.dispose();
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('桌面周表、课程操作、迷你课表和分屏', (tester) async {
    final calls = <MethodCall>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      return null;
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    final platform = tester.binding.platformDispatcher;
    addTearDown(() {
      messenger.setMockMethodCallHandler(_channel, null);
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
      platform.clearPlatformBrightnessTestValue();
      platform.clearTextScaleFactorTestValue();
    });
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = SettingsStore(prefs, FakeCredentialStore());
    await store.load();
    final widgets = WidgetPublisher(enabled: false);
    final frame = GlobalKey();
    final desktop = DesktopController(prefs, now: () => _now);
    final electricity = ElectricityApi(
      client: MockClient((_) async => fail('不应发送电费请求')),
    );
    await tester.pumpWidget(
      RepaintBoundary(
        key: frame,
        child: NewClassApp(
          store: store,
          widgets: widgets,
          desktop: desktop,
          windowsUpdate: WindowsUpdate(
            prefs,
            client: MockClient((_) async => fail('不应发送更新请求')),
          ),
          now: () => _now,
          enablePlatformServices: false,
          electricityService: ElectricityService(
            api: electricity,
            store: store,
            widgets: widgets,
          ),
          scheduleService: ScheduleService(store: store, widgets: widgets),
        ),
      ),
    );
    Future<void> capture(String name) async {
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      if (_output == null) return;
      final images = tester.widgetList<Image>(find.byType(Image)).toList();
      for (final image in images) {
        await tester.runAsync(
          () => precacheImage(image.image, frame.currentContext!),
        );
      }
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        final boundary =
            frame.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage(
          pixelRatio: name == 'mini' ? 3 : 1.5,
        );
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        final file = File('$_output/$name.png');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(bytes!.buffer.asUint8List());
      });
    }

    await capture('welcome');
    expect(find.text('教务账号'), findsWidgets);
    expect(find.byType(TextField), findsNWidgets(3));
    await store.saveSetup(
      account: 'example',
      password: 'example',
      roomNo: '1234',
    );
    await store.saveSchedule(_sample());
    await store.setSemesterStart(_start);
    store.balance = ElectricityBalance(
      degree: '42.68',
      fetchedAt: _now.subtract(const Duration(minutes: 30)),
    );
    final tasks = TaskStore.of(store);
    await tasks.ensureLoaded();
    for (final (i, title) in ['提交实验报告', '复习第三章'].indexed) {
      await tasks.save(
        tasks.session,
        TaskItem(
          title: title,
          due: _now.add(Duration(hours: 7 + i * 2, minutes: 13)),
        ),
      );
    }
    await capture('week');
    expect(find.text('距上课 23 分钟'), findsOneWidget);
    expect(find.text('第 12 周'), findsWidgets);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    await tester.enterText(find.byType(TextField), '快递身份码');
    await tester.pumpAndSettle();
    expect(find.text('淘宝与拼多多'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    final marker = find.byKey(const ValueKey('desktop-selection'));
    final startY = tester.getTopLeft(marker).dy;
    Future<void> choose(String tab) async {
      await tester.tap(find.byKey(ValueKey('main-$tab')));
      await tester.pump();
    }

    await choose('study');
    await tester.pump(const Duration(milliseconds: 65));
    final halfway = tester.getTopLeft(marker).dy;
    final entering = find.ancestor(
      of: find.byType(StudyScreen),
      matching: find.byType(FadeTransition),
    );
    expect(
      tester
          .widgetList<FadeTransition>(entering)
          .any((f) => f.opacity.value > 0 && f.opacity.value < 1),
      isTrue,
    );
    await capture('study');
    expect(halfway, greaterThan(startY));
    expect(halfway, lessThan(tester.getTopLeft(marker).dy));
    await choose('campus');
    await capture('campus');
    await choose('settings');
    await capture('settings');
    await choose('today');
    await capture('today');
    await choose('week');
    await tester.pump(const Duration(milliseconds: 50));
    await choose('study');
    await tester.pump(const Duration(milliseconds: 55));
    await choose('week');
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(marker).dy, closeTo(startY, .01));
    expect(find.byType(DesktopAgendaPanel), findsOneWidget);
    final course = find.textContaining('数据结构').first;
    await tester.tap(course);
    platform.platformBrightnessTestValue = Brightness.dark;
    await capture('details');
    expect(find.text('添加作业'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(DesktopAgendaPanel), findsOneWidget);
    await tester.tap(
      course,
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(find.text('复制教室'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    platform.platformBrightnessTestValue = Brightness.light;
    await tester.tap(find.byTooltip('课表小窗'));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(320, 150);
    await capture('mini');
    expect(find.byType(MiniSchedule), findsOneWidget);
    expect(calls.last.arguments['mini'], true);
    await desktop.setPalette('mint');
    await desktop.resizeText(1.3);
    await capture('mini-mint');
    await desktop.chooseLayout(MiniLayout.bar);
    tester.view.physicalSize = const Size(420, 60);
    await capture('bar-large');
    expect(calls.last.arguments['layout'], 'bar');
    await tester.tap(find.byTooltip('小窗选项'));
    await tester.pumpAndSettle();
    expect(calls.last.method, 'miniMenu');
    await desktop.resizeText(1);
    await desktop.setPalette('');
    await capture('bar');
    expect(find.text('高等数学'), findsOneWidget);
    await desktop.chooseLayout(MiniLayout.week);
    tester.view.physicalSize = const Size(800, 560);
    await capture('mini-week');
    expect(find.byKey(const ValueKey('week-days')), findsOneWidget);
    await desktop.changePassThrough(true);
    expect(calls.last.arguments['passThrough'], true);
    await desktop.chooseLayout(MiniLayout.card);
    expect(calls.last.arguments['passThrough'], false);
    tester.view.physicalSize = const Size(320, 150);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('置顶'));
    await tester.pumpAndSettle();
    expect(calls.last.arguments['topmost'], true);
    await tester.tap(find.text('高等数学'));
    tester.view.physicalSize = const Size(1280, 800);
    await tester.pumpAndSettle();
    expect(find.text('添加作业'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(680, 780);
    await capture('split');
    expect(find.byType(DesktopAgendaPanel), findsNothing);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.pumpAndSettle();
    expect(find.text('第 13 周'), findsWidgets);
    for (final scale in [1.25, 1.5, 2.0]) {
      platform.textScaleFactorTestValue = scale;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    platform.clearTextScaleFactorTestValue();
    for (final tab in ['today', 'study', 'campus', 'settings']) {
      await tester.tap(find.byKey(ValueKey('main-$tab')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    expect(find.text('桌面组件'), findsNothing);
    expect(find.text('迷你课表'), findsOneWidget);
    await tester.tap(find.text('关闭窗口时留在系统托盘'));
    await tester.pumpAndSettle();
    expect(calls.last.arguments, {'closeToTray': true});
    expect(prefs.getBool('desktop.tray'), true);
    expect(prefs.getBool('desktop.startup'), isNull);
    await desktop.configure(launch: true, small: true);
    expect(calls.last.arguments['startupMini'], true);
    await desktop.setOption(MiniOption.locked, true);
    await desktop.setOpacity(.7);
    await desktop.setRadius(20);
    await desktop.setPalette('mint');
    await desktop.chooseLayout(MiniLayout.week);
    final restored = DesktopController(prefs);
    expect(restored.layout, MiniLayout.week);
    expect(restored.startupMini, isTrue);
    expect(restored.passThrough, isFalse);
    expect(restored.options[MiniOption.locked], true);
    expect(restored.opacity, .7);
    expect(restored.radius, 20);
    expect(restored.palette, 'mint');
    restored.dispose();
    platform.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      disableAnimations: true,
    );
    addTearDown(platform.clearAccessibilityFeaturesTestValue);
    await tester.pump();
    await choose('week');
    await tester.pump();
    expect(find.byType(DesktopAgendaPanel), findsNothing);
    final pane = find.byKey(const ValueKey('week-days'));
    expect(pane, findsOneWidget);
    for (final element
        in find
            .ancestor(of: pane, matching: find.byType(FadeTransition))
            .evaluate()) {
      expect((element.widget as FadeTransition).opacity.value, 1);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
