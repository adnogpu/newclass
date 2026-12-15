import 'dart:convert';

import 'package:campus_bridge/campus_bridge.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/widgets/ios_widgets.dart';
import 'package:newclass/core/widgets/planner_bridge.dart';
import 'package:newclass/core/widgets/widget_data.dart';
import 'package:newclass/core/widgets/widget_options.dart';
import 'package:newclass/features/settings/widget_preferences.dart';
import 'package:newclass/features/settings/widget_settings_page.dart';
import 'package:newclass/features/weather/weather_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('newclass/iosWidgets');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(backgroundChannel, null);
  });

  test(
    'iOS delivers the original projections without an extension check',
    () async {
      final calls = <String>[];
      final payloads = <String, Object?>{};
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'publish');
        final args = call.arguments as Map;
        final key = args['key'] as String;
        calls.add(key);
        payloads[key] = jsonDecode(args['data'] as String);
        return null;
      });
      messenger.setMockMethodCallHandler(backgroundChannel, (call) async {
        calls.add('reminder.${call.method}');
        return true;
      });
      final publisher = WidgetPublisher();
      await publisher.publishAll(schedule: null, semesterStart: null);
      await publishTasks([
        {'title': '报告', 'due': 42},
      ]);
      await publishCountdowns([]);
      await IOSWidgetBridge.publish(WeatherService.cacheKey, '{"data":{}}');
      await publisher.setError(schedule: false, failed: true);
      expect(calls, [
        'today_schedule_json',
        'reminder.schedule',
        'electricity_json',
        'planner_tasks',
        'reminder.tasks',
        'planner_countdowns',
        WeatherService.cacheKey,
        'electricity_error',
      ]);
      expect(payloads['today_schedule_json'], {'state': 'unsynced'});
      expect((payloads['electricity_json'] as Map)['state'], 'none');
      expect(payloads['planner_tasks'], [
        {'title': '报告', 'due': 42},
      ]);
      expect(payloads['planner_countdowns'], isEmpty);
      expect(payloads['electricity_error'], isTrue);
      expect(payloads[WeatherService.cacheKey], {'data': {}});
    },
  );

  test('host errors do not block reminder refresh', () async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(backgroundChannel, (call) async {
      calls.add(call.method);
      return true;
    });
    await publishTasks([]);
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => throw PlatformException(code: 'unavailable'),
    );
    await WidgetPublisher().publishSchedule(
      schedule: null,
      semesterStart: null,
    );
    expect(calls, ['tasks', 'schedule']);
  });

  testWidgets(
    'standalone build explains unavailable features without pin actions',
    (tester) async {
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => {'available': false},
      );
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: WidgetPreferences())),
      );
      await tester.tap(find.text('桌面组件与实时活动'));
      await tester.pumpAndSettle();
      expect(find.textContaining('本地提醒可继续使用'), findsOneWidget);
      expect(find.byType(SwitchListTile), findsNothing);
      expect(find.byIcon(Icons.add), findsNothing);
    },
  );

  testWidgets('iOS 15 keeps widgets available without live activities', (
    tester,
  ) async {
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => {'available': true, 'supported': false},
    );
    await tester.pumpWidget(const MaterialApp(home: WidgetSettingsPage()));
    await tester.pumpAndSettle();
    expect(find.text('添加到主屏幕'), findsOneWidget);
    expect(find.textContaining('iOS 16.1'), findsOneWidget);
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).onChanged,
      isNull,
    );
  });

  testWidgets(
    'extension shows all eight options and persists live activity choice',
    (tester) async {
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      var live = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'setLive') live = call.arguments as bool;
        return {
          'available': true,
          'supported': true,
          'authorized': true,
          'enabled': live,
        };
      });
      await tester.pumpWidget(const MaterialApp(home: WidgetSettingsPage()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('课程实时活动'));
      await tester.pumpAndSettle();
      expect(live, isTrue);
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isTrue,
      );
      for (final kind in CampusWidget.values) {
        await tester.scrollUntilVisible(find.text(kind.title), 100);
        expect(find.text(kind.title), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    },
  );
}
