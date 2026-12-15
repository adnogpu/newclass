import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/update/apk_installer.dart';
import 'package:newclass/core/update/update_settings.dart';
import 'package:newclass/features/update/update_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:newclass/data/update_service.dart';

Map<String, dynamic> _payload({
  int code = 12,
  String versionName = '1.0.2',
  String notes = 'Automated build',
}) => {
  'versionName': versionName,
  'versionCode': code,
  'apk': 'newclass.apk',
  'sha256': 'a' * 64,
  'size': 84 * 1024 * 1024,
  'publishedAt': '2026-11-25T11:00:00Z',
  'notes': notes,
};

void main() {
  test('parses update metadata and builds proxy URLs', () {
    final info = UpdateInfo.fromJson(_payload());
    expect(info.versionName, '1.0.2');
    expect(info.versionCode, 12);
    expect(info.apk, 'newclass.apk');
    expect(info.sizeMb, closeTo(84, 0.01));
    expect(
      info.downloadUrl,
      'https://v4.gh-proxy.org/https://github.com/adnogpu/newclass/releases/download/latest/newclass.apk',
    );
    expect(UpdateRoute.cdn.asset(info.apk).host, 'cdn.gh-proxy.org');
  });

  test('rejects unsafe or incomplete metadata', () {
    expect(
      () => UpdateInfo.fromJson({..._payload(), 'apk': '../evil.apk'}),
      throwsA(isA<UpdateException>()),
    );
    expect(
      () => UpdateInfo.fromJson({..._payload(), 'sha256': 'abc'}),
      throwsA(isA<UpdateException>()),
    );
    expect(
      () => UpdateInfo.fromJson({..._payload(), 'versionCode': 0}),
      throwsA(isA<UpdateException>()),
    );
  });

  test('compares version codes', () {
    expect(UpdateService.isNewer(12, 3), isTrue);
    expect(UpdateService.isNewer(3, 3), isFalse);
    expect(UpdateService.isNewer(2, 3), isFalse);
  });

  test('compares dotted version names', () {
    expect(UpdateService.compareVersionNames('1.1.2', '1.1.1'), greaterThan(0));
    expect(UpdateService.compareVersionNames('1.1', '1.1.0'), 0);
    expect(
      UpdateService.compareVersionNames('1.10.0', '1.9.9'),
      greaterThan(0),
    );
    expect(
      UpdateService.compareVersionNames('v1.0.2', '1.0.1'),
      greaterThan(0),
    );
  });

  test('combines every release between installed and latest versions', () {
    final info = UpdateInfo.fromJson({
      ..._payload(code: 30, versionName: '1.1.2', notes: 'latest fix'),
      'history': [
        {'versionName': '1.1.2', 'notes': 'latest fix'},
        {'versionName': '1.1.1', 'notes': 'middle fix'},
        {'versionName': '1.1.0', 'notes': 'old feature'},
        {'versionName': '1.0.13', 'notes': 'already installed'},
      ],
    });

    final upgrade = info.forUpgradeFrom('1.1.0');
    expect(upgrade.notes, contains('## 1.1.2'));
    expect(upgrade.notes, contains('latest fix'));
    expect(upgrade.notes, contains('## 1.1.1'));
    expect(upgrade.notes, contains('middle fix'));
    expect(upgrade.notes, isNot(contains('old feature')));
    expect(upgrade.notes, isNot(contains('already installed')));
    expect(upgrade.publishedAt, DateTime.utc(2026, 11, 25, 11));
  });

  test('keeps latest notes unchanged for a single-version upgrade', () {
    final info = UpdateInfo.fromJson({
      ..._payload(code: 30, versionName: '1.1.2', notes: 'latest fix'),
      'history': [
        {'versionName': '1.1.2', 'notes': 'latest fix'},
        {'versionName': '1.1.1', 'notes': 'middle fix'},
      ],
    });

    final upgrade = info.forUpgradeFrom('1.1.1');
    expect(upgrade.notes, 'latest fix');
    expect(upgrade.notes, isNot(contains('## 1.1.2')));
  });

  test('keeps latest notes when the installed version is unknown', () {
    final info = UpdateInfo.fromJson({
      ..._payload(versionName: '1.1.2'),
      'history': [
        {'versionName': '1.1.1', 'notes': 'middle fix'},
      ],
    });
    expect(info.forUpgradeFrom('').notes, 'Automated build');
  });

  test('falls back to top-level notes when history is unavailable', () {
    final info = UpdateInfo.fromJson(
      _payload(versionName: '1.1.2', notes: 'fallback notes'),
    );
    expect(info.forUpgradeFrom('1.0.13').notes, 'fallback notes');
  });

  test('fetches version.json through gh-proxy first', () async {
    final client = MockClient((request) async {
      expect(request.url.host, 'v4.gh-proxy.org');
      return http.Response(
        jsonEncode(_payload()),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    final service = UpdateService(client: client);
    final info = await service.fetchLatest();
    expect(info.versionCode, 12);
    service.close();
  });

  const hosts = [
    'v4.gh-proxy.org',
    'gh-proxy.org',
    'v6.gh-proxy.org',
    'cdn.gh-proxy.org',
  ];

  test('metadata and package use exactly four routes in order', () async {
    final calls = <String>[];
    final service = UpdateService(
      client: MockClient((request) async {
        expect(request.followRedirects, isFalse);
        expect(request.url.scheme, 'https');
        expect(
          request.url.path,
          '/https://github.com/adnogpu/newclass/releases/download/latest/version.json',
        );
        calls.add(request.url.host);
        return switch (calls.length) {
          1 => http.Response('down', 502),
          2 => http.Response('<html>', 200),
          3 => http.Response(jsonEncode(_payload(code: 3)), 200),
          _ => http.Response(jsonEncode(_payload(code: 13)), 200),
        };
      }),
    );
    addTearDown(service.close);
    expect((await service.fetchLatest(minimumCode: 12)).versionCode, 13);
    expect(calls, hosts);
    expect(
      UpdateRoute.automatic.candidates.map((e) => e.asset('newclass.apk').host),
      hosts,
    );
  });

  test(
    'all routes fail closed, manual mode only attempts the selected host',
    () async {
      final calls = <String>[];
      final service = UpdateService(
        client: MockClient((request) async {
          calls.add(request.url.host);
          return http.Response(
            'redirect',
            302,
            headers: {'location': 'https://github.com'},
          );
        }),
      );
      addTearDown(service.close);
      await expectLater(service.fetchLatest(), throwsA(isA<UpdateException>()));
      expect(calls, hosts);
      calls.clear();
      await expectLater(
        service.fetchLatest(route: UpdateRoute.ipv6),
        throwsA(isA<UpdateException>()),
      );
      expect(calls, ['v6.gh-proxy.org']);
    },
  );

  test(
    'stale versions, mixed metadata and invalid sizes are rejected',
    () async {
      for (final value in [null, 0, -5, 4.3, 1 << 40]) {
        expect(
          () => UpdateInfo.fromJson({..._payload(), 'size': value}),
          throwsA(isA<UpdateException>()),
        );
      }
      final cached = UpdateInfo.fromJson(_payload());
      var calls = 0;
      final service = UpdateService(
        client: MockClient((request) async {
          calls++;
          return http.Response(
            jsonEncode(switch (calls) {
              1 => _payload(code: 11),
              2 => {..._payload(), 'size': 3456},
              3 => {..._payload(), 'sha256': 'b' * 64},
              _ => _payload(code: 14),
            }),
            200,
          );
        }),
      );
      addTearDown(service.close);
      expect((await service.fetchLatest(cached: cached)).versionCode, 14);
      expect(calls, 4);
    },
  );

  test('full history survives cache and differential view', () {
    final info = UpdateInfo.fromJson({
      ..._payload(),
      'history': [
        {'versionName': '1.0.1', 'notes': 'prior'},
        {'versionName': '1.0.0', 'notes': 'original'},
        {'versionName': '1.0.1', 'notes': 'duplicate'},
      ],
    });
    final view = UpdateInfo.fromJson(info.toJson()).forUpgradeFrom('1.0.0');
    expect(view.notes, isNot(contains('original')));
    expect(view.fullHistory, contains('original'));
    expect(view.fullHistory, isNot(contains('duplicate')));
    expect('Automated build'.allMatches(view.fullHistory), hasLength(1));
  });

  test(
    'skip is per build, automatic and route choices persist separately',
    () async {
      SharedPreferences.setMockInitialValues({});
      final settings = await UpdateSettings.load();
      expect(settings.shouldPrompt(12), isTrue);
      await settings.skip(12);
      await settings.select(UpdateRoute.cdn);
      expect(settings.shouldPrompt(12), isFalse);
      expect(settings.shouldPrompt(13), isTrue);
      await settings.setAutomatic(false);
      final restored = await UpdateSettings.load();
      expect(restored.shouldPrompt(13), isFalse);
      expect(restored.route, UpdateRoute.cdn);
      await restored.skip(null);
      await restored.setAutomatic(true);
      expect(restored.shouldPrompt(12), isTrue);
    },
  );

  test('restored task computes progress and time from native snapshot', () {
    final task = UpdateDownload.fromMap({
      ..._payload(),
      'state': 'downloading',
      'received': 42 << 20,
      'speed': 2 << 20,
    });
    expect(task.active, isTrue);
    expect(task.progress, .5);
    expect(task.remainingSeconds, 21);
  });

  testWidgets(
    'background, resume, cancel and retry retain the selected route',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'update.route': 'v6.gh-proxy.org',
        'update.release': jsonEncode(_payload()),
      });
      const channel = MethodChannel('newclass/native');
      var state = 'downloading';
      var starts = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        switch (call.method) {
          case 'appVersion':
            return {'code': 10, 'name': '1.0.0'};
          case 'updateStatus':
            return {
              ..._payload(),
              'host': 'v6.gh-proxy.org',
              'state': state,
              'received': 42 << 20,
              'speed': 2 << 20,
            };
          case 'cancelUpdate':
            state = 'cancelled';
            return null;
          case 'startUpdate':
            starts++;
            expect(call.arguments['route'], 'v6.gh-proxy.org');
            expect(call.arguments['sha256'], 'a' * 64);
            state = 'queued';
            return null;
          default:
            fail('Unexpected ${call.method}');
        }
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: UpdatePreferences())),
      );
      await tester.pumpAndSettle();
      Future<void> open() =>
          openUpdateCenter(tester.element(find.byType(UpdatePreferences)));
      var dialog = open();
      await tester.pumpAndSettle();
      expect(find.textContaining('2.0 MB/s'), findsOneWidget);
      expect(find.textContaining('21 秒'), findsOneWidget);
      await tester.tap(find.text('后台下载'));
      await tester.pumpAndSettle();
      await dialog;
      expect(state, 'downloading');
      dialog = open();
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消下载'));
      await tester.pumpAndSettle();
      expect(state, 'cancelled');
      await tester.tap(find.text('重试下载'));
      await tester.pumpAndSettle();
      expect(starts, 1);
      expect(find.textContaining('等待网络或系统调度'), findsOneWidget);
      await tester.tap(find.text('后台下载'));
      await tester.pumpAndSettle();
      await dialog;
    },
  );

  testWidgets(
    'notification opens offline even with automatic checks off and never installs unprompted',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'update.automatic': false,
        'update.skipped': 12,
        'update.release': jsonEncode(_payload()),
      });
      final calls = <String>[];
      const channel = MethodChannel('newclass/native');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call.method);
        return switch (call.method) {
          'appVersion' => {'code': 10, 'name': '1.0.0'},
          'updateStatus' => {
            ..._payload(),
            'state': 'ready',
            'received': 84 << 20,
          },
          _ => null,
        };
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: UpdatePreferences())),
      );
      await tester.pumpAndSettle();
      final context = tester.element(find.byType(UpdatePreferences));
      await checkAutomaticUpdate(context);
      expect(calls, ['updateStatus']);
      if (!context.mounted) fail('Missing settings');
      final dialog = openUpdateCenter(context);
      await tester.pumpAndSettle();
      expect(find.text('立即安装'), findsOneWidget);
      expect(calls, isNot(contains('installApk')));
      await tester.tap(find.text('立即安装'));
      await tester.pumpAndSettle();
      expect(calls, contains('installApk'));
      await tester.tap(find.text('稍后'));
      await tester.pumpAndSettle();
      await dialog;
    },
  );
}
