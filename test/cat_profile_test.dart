import 'dart:convert';

import 'package:campus_bridge/campus_bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/features/schedule/campus_cat.dart';
import 'package:newclass/features/schedule/cat_profile.dart';
import 'package:newclass/features/tasks/task_model.dart';
import 'package:newclass/features/tasks/task_store.dart';
import 'package:newclass/features/weather/weather_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';
import 'weather/campus_weather_test.dart' show responseData;

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late SharedPreferences prefs;
  late SettingsStore settings;
  const account = 'cat-test-a';
  final due = DateTime(2026, 12, 16, 16);
  final task = TaskItem(title: '复习', id: 'private-task', due: due);
  CatProfile read([String owner = account]) =>
      CatProfile.fromJson(jsonDecode(prefs.getString(catProfileKey(owner))!));

  setUp(() async {
    messenger.setMockMethodCallHandler(backgroundChannel, (call) async => true);
    addTearDown(
      () => messenger.setMockMethodCallHandler(backgroundChannel, null),
    );
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    settings = SettingsStore(prefs, FakeCredentialStore());
    await settings.load();
    await settings.saveSetup(
      account: account,
      password: 'test',
      roomNo: '1001',
    );
  });

  Widget app(Widget child, {bool reduce = false}) =>
      ChangeNotifierProvider.value(
        value: settings,
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              disableAnimations: reduce,
              textScaler: TextScaler.linear(reduce ? 1.7 : 1),
            ),
            child: child!,
          ),
          home: child,
        ),
      );

  test('same ID survives edits and duplicate calls, separate accounts never share rewards', () async {
    await rewardTask(settings, task.occurrence(completed: due));
    expect(prefs.containsKey(catProfileKey(account)), isFalse);
    await Future.wait([
      rewardTask(settings, task),
      rewardTask(settings, task),
      rewardTask(
        settings,
        TaskItem(id: task.id, title: '延期', due: DateTime(2027)),
      ),
      rewardTask(settings, TaskItem(title: task.title, due: due)),
    ]);
    expect(read().fish, 2);
    final key = catProfileKey(' $account ');
    expect(key, isNot(contains(account)));
    expect(prefs.getString(key), isNot(contains(task.id)));
    expect(prefs.getString(key), isNot(contains(task.title)));
    await settings.updateAccount('student-b', password: 'sample-b');
    await rewardTask(settings, task);
    expect(read('student-b').fish, 1);
    expect(read().fish, 2);
    settings.password = '';
    await rewardTask(settings, TaskItem(title: '无账号', due: due));
    expect(read('student-b').fish, 1);
  });

  test(
    'account switch ahead of queued reward discards stale completion',
    () async {
      final change = settings.updateAccount('student-b', password: 'sample-b');
      await Future.wait([change, rewardTask(settings, task)]);
      expect(
        prefs.getKeys().where((key) => key.startsWith('cat.v1.')),
        isEmpty,
      );
    },
  );

  test('weekly series IDs are scoped to due dates', () async {
    final weekly = TaskItem(title: '周报', due: due, weekly: true);
    await rewardTask(settings, weekly);
    await rewardTask(settings, weekly);
    await rewardTask(settings, weekly.nextWeek());
    expect(read().fish, 2);
  });

  test(
    'weekly toggle gives one reward per archive even after undo and redo',
    () async {
      final store = TaskStore(
        settings,
        clock: () => due,
        publish: (_) async {},
      );
      final weekly = TaskItem(title: '周报', due: due, weekly: true);
      await store.save(store.session, weekly);
      await store.toggle(store.session, weekly);
      expect(read().fish, 1);
      await store.toggle(
        store.session,
        store.items.singleWhere((task) => task.done),
      );
      await store.toggle(
        store.session,
        store.items.singleWhere((task) => !task.weekly),
      );
      expect(read().fish, 1);
      await store.toggle(
        store.session,
        store.items.singleWhere((task) => task.weekly),
      );
      expect(read().fish, 2);
    },
  );

  test(
    'damaged or inconsistent backup data cannot grant a role or reset history',
    () async {
      final key = catProfileKey(account);
      await prefs.setString(key, '{');
      await rewardTask(settings, task);
      expect(prefs.getString(key), '{');
      expect(
        () => CatProfile.fromJson({
          'enabled': true,
          'nickname': '小猫',
          'role': 'silver',
          'rewarded': [],
        }),
        throwsFormatException,
      );
    },
  );

  testWidgets(
    'entry opens profile, touch responds, nickname and earned role persist',
    (tester) async {
      for (var i = 0; i < 3; i++) {
        await rewardTask(settings, TaskItem(title: '作业 $i', due: due));
      }
      await tester.pumpWidget(
        app(const Scaffold(body: CatEntry(CatScene.bag))),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(CampusCat));
      await tester.pumpAndSettle();
      expect(find.text('小鱼干 × 3'), findsOneWidget);
      await tester.tap(find.byType(CampusCat).first);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('呼噜噜，好舒服'), findsOneWidget);
      expect(find.byType(TweenAnimationBuilder<double>), findsWidgets);
      await tester.pumpAndSettle();
      await tester.tap(find.text('小橘'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), '   ');
      await tester.pump();
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '保存'))
            .onPressed,
        isNull,
      );
      await tester.enterText(find.byType(TextFormField), ' 小雪 ');
      await tester.pump();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(read().nickname, '小雪');
      await tester.ensureVisible(find.text('银渐层'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('银渐层'));
      await tester.pumpAndSettle();
      expect(read().role, CatRole.silver);
      expect(read().fish, 3);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        tester.widget<CampusCat>(find.byType(CampusCat)).role,
        CatRole.silver,
      );
      await settings.updateAccount('other-account', password: 'sample-b');
      await tester.pumpAndSettle();
      expect(
        tester.widget<CampusCat>(find.byType(CampusCat)).role,
        CatRole.ginger,
      );
    },
  );

  testWidgets('switching accounts discards the old nickname editor', (
    tester,
  ) async {
    await tester.pumpWidget(app(const CatProfilePage()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('小橘'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '旧账号草稿');
    await settings.updateAccount('other-account', password: 'sample-b');
    await tester.pumpAndSettle();
    expect(find.text('旧账号草稿'), findsNothing);
    expect(find.text('账号已变化，请重新编辑'), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(find.text('小鱼干 × 0'), findsOneWidget);
    expect(prefs.containsKey(catProfileKey('other-account')), isFalse);
  });

  testWidgets(
    'disable pauses earning and hides entry until re-enabled in settings',
    (tester) async {
      await rewardTask(settings, task);
      await tester.pumpWidget(app(const CatProfilePage()));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      expect(read().enabled, isFalse);
      expect(find.byType(CampusCat), findsNothing);
      await rewardTask(settings, TaskItem(title: '暂停', due: due));
      expect(read().fish, 1);
      await tester.pumpWidget(
        app(const Scaffold(body: CatEntry(CatScene.bag))),
      );
      await tester.pumpAndSettle();
      expect(find.byType(CampusCat), findsNothing);
      await tester.pumpWidget(app(const CatProfilePage()));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      expect(find.text('小鱼干 × 1'), findsOneWidget);
    },
  );

  testWidgets(
    'reduced motion keeps accessible touch feedback on narrow screens',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 860));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(app(const CatProfilePage(), reduce: true));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(CampusCat).first);
      await tester.pumpAndSettle();
      expect(find.text('呼噜噜，好舒服'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(CampusCat),
          matching: find.byType(AnimatedSwitcher),
        ),
        findsNothing,
      );
      expect(
        find.ancestor(
          of: find.byType(CampusCat).first,
          matching: find.byType(TweenAnimationBuilder<double>),
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'fresh cached weather combines with holiday outfit and expires independently',
    (tester) async {
      Future<CampusCat> show(DateTime now) async {
        await tester.pumpWidget(
          app(Scaffold(body: CatEntry(CatScene.reading, now: now))),
        );
        await tester.pumpAndSettle();
        return tester.widget<CampusCat>(find.byType(CampusCat));
      }

      final now = DateTime(2026, 9, 25, 12);
      for (final (code, temp, weather) in [
        (61, 12, CatWeather.umbrella),
        (71, 1, CatWeather.scarf),
        (0, 32, CatWeather.fan),
      ]) {
        final data = responseData(now);
        data['current']['weather_code'] = code;
        data['current']['temperature_2m'] = temp;
        await prefs.setString(
          WeatherService.cacheKey,
          jsonEncode({'data': data, 'fetchedAt': now.toIso8601String()}),
        );
        final cat = await show(now);
        expect(cat.weather, weather);
        expect(cat.festival, CatFestival.moon);
        expect(cat.scene, CatScene.reading);
      }
      expect((await show(now.add(const Duration(hours: 1)))).weather, isNull);
      expect((await show(DateTime(2026, 10, 4))).festival, CatFestival.ribbon);
      expect((await show(DateTime(2027, 6, 9))).festival, CatFestival.leaf);
      await prefs.setString(WeatherService.cacheKey, 'unreadable');
      final normal = await show(due);
      expect(normal.festival, isNull);
      expect(normal.weather, isNull);
    },
  );
}
