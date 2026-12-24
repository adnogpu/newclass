import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/data/update_service.dart';
import 'package:newclass/desktop/windows_update.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _api =
    'https://api.github.com/repos/adnogpu/newclass/releases/tags/windows-stable';
const _download =
    'https://github.com/adnogpu/newclass/releases/download/windows-stable';
const _exe = 'NewClass-Setup-x64.exe';
const _body = [1, 2, 3, 4, 5];
const _channel = MethodChannel('newclass/desktop');

List<int> _json(Object value) => utf8.encode(jsonEncode(value));

Map<String, Object> _asset(String name, List<int> bytes) => {
  'name': name,
  'state': 'uploaded',
  'size': bytes.length,
  'digest': 'sha256:${sha256.convert(bytes)}',
  'browser_download_url': '$_download/$name',
};

class _Release {
  _Release({Map<String, Object?> fields = const {}}) {
    manifest = _json({
      'versionName': '1.9.0',
      'versionCode': 40,
      'notes': '修复桌面课表',
      'publishedAt': '2026-12-24T12:00:00Z',
      'sha256': sha256.convert(_body).toString(),
      'size': _body.length,
      ...fields,
    });
    metadata = _asset('windows.json', manifest);
    release = {
      'tag_name': 'windows-stable',
      'draft': false,
      'prerelease': false,
      'html_url':
          'https://github.com/adnogpu/newclass/releases/tag/windows-stable',
      'assets': [metadata, installer],
    };
  }

  late final List<int> manifest;
  late final Map<String, Object> metadata;
  final installer = _asset(_exe, _body);
  late final Map<String, Object> release;
  final requests = <Uri>[];

  MockClient client({http.Response Function(Uri url)? asset}) =>
      MockClient((request) async {
        expectSync(request.followRedirects, isFalse);
        expectSync(request.url.scheme, 'https');
        requests.add(request.url);
        if (request.url.toString() == _api) {
          return http.Response.bytes(_json(release), 200);
        }
        if (asset != null) return asset(request.url);
        expectSync(request.url.path, endsWith('/windows.json'));
        return http.Response.bytes(manifest, 200);
      });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final rejected = throwsA(isA<UpdateException>());

  final dist = Platform.environment['NEWCLASS_WINDOWS_DIST'];
  if (dist != null) {
    test('离线验证实际发布清单与安装程序，不运行下载的程序', () async {
      final data = _Release();
      final manifest = await File('$dist/windows.json').readAsBytes();
      final installer = await File('$dist/$_exe').readAsBytes();
      data.release['assets'] = [
        _asset('windows.json', manifest),
        _asset(_exe, installer),
      ];
      final source = WindowsUpdateSource(
        data.client(
          asset: (url) => http.Response.bytes(
            url.path.endsWith(_exe) ? installer : manifest,
            200,
          ),
        ),
        route: null,
      );
      final release = await source.fetchLatest();
      expect(release.newerThan(release.version), isFalse);
      expect(release.newerThan('1.9.0+39'), isTrue);
      final file = await source.download(release, onProgress: (_, _, _) {});
      addTearDown(() => file.parent.delete(recursive: true));
      expect(
        await sha256.bind(file.openRead()).single,
        sha256.convert(installer),
      );
      expect(data.requests.length, 3);
    });
  }

  test('只从固定 API 获取发布信息，按语义版本再按构建号判断更新', () async {
    final data = _Release();
    final latest = await WindowsUpdateSource(data.client()).fetchLatest();
    expect(data.requests.map((url) => url.toString()), [
      _api,
      'https://v4.gh-proxy.org/$_download/windows.json',
    ]);
    expect(latest.version, '1.9.0+40');
    expect(latest.notes, '修复桌面课表');
    expect(latest.publishedAt, DateTime.utc(2026, 12, 24, 12));
    expect(latest.newerThan('1.8.99+999'), isTrue);
    expect(latest.newerThan('1.9.0+39'), isTrue);
    for (final version in [
      '1.9.0+40',
      '1.9.0+41',
      '1.9.1+1',
      '1.10.0+1',
      '2.0.0+1',
    ]) {
      expect(latest.newerThan(version), isFalse);
    }
    for (final version in [null, '', '1.9.0', 'v1.9.0+1', '1.9.0+bad']) {
      expect(() => latest.newerThan(version), rejected);
    }
  });

  test('API 失败或跳转时禁止从镜像补充发布信息', () async {
    for (final status in [301, 302, 403, 404, 500]) {
      final calls = <Uri>[];
      final source = WindowsUpdateSource(
        MockClient((request) async {
          calls.add(request.url);
          expectSync(request.followRedirects, isFalse);
          return http.Response(
            '',
            status,
            headers: {'location': 'https://gh-proxy.org/$_api'},
          );
        }),
      );
      await expectLater(source.fetchLatest(), rejected);
      expect(calls.map((url) => url.toString()), [_api]);
    }
  });

  test('草稿、预发布、错误仓库或标签、缺失及重复的资产均不可用', () async {
    for (final change in <void Function(_Release)>[
      (d) => d.release['draft'] = true,
      (d) => d.release.remove('draft'),
      (d) => d.release['prerelease'] = true,
      (d) => d.release.remove('prerelease'),
      (d) => d.release['tag_name'] = 'latest',
      (d) => d.release['html_url'] =
          'https://github.com/other/newclass/releases/tag/windows-stable',
      (d) => d.release['assets'] = [d.installer],
      (d) => d.release['assets'] = [d.metadata, d.installer, d.installer],
      (d) => d.metadata['name'] = 'version.json',
      (d) => d.installer['name'] = 'setup.exe',
      (d) => d.installer['browser_download_url'] = 'http://example.com/$_exe',
      (d) => d.metadata['state'] = 'open',
      (d) => d.installer.remove('state'),
      (d) => d.metadata['digest'] = 'sha1:${'a' * 64}',
      (d) => d.installer['digest'] = 'sha256:bad',
      (d) => d.installer.remove('digest'),
      (d) => d.metadata['size'] = 1024 * 1024 + 1,
      (d) => d.installer['size'] = 0,
      (d) => d.installer['size'] = 1024 * 1024 * 1024 + 1,
    ]) {
      final data = _Release();
      change(data);
      await expectLater(
        WindowsUpdateSource(data.client()).fetchLatest(),
        rejected,
      );
      expect(data.requests, hasLength(1));
    }
  });

  test('即使清单摘要正确也拒绝错误字段、预发布版本及与 GitHub 不符的安装包', () async {
    for (final fields in <Map<String, Object?>>[
      {'versionName': '1.9.0-beta'},
      {'versionName': '1.9'},
      {'versionName': null},
      {'versionCode': '41'},
      {'versionCode': 0},
      {'versionCode': 40.0},
      {'notes': null},
      {'publishedAt': 'unknown'},
      {'publishedAt': 20261224},
      {'sha256': 'sha256:${sha256.convert(_body)}'},
      {'sha256': 'b' * 64},
      {'size': _body.length + 1},
      {'size': _body.length.toDouble()},
    ]) {
      final data = _Release(fields: fields);
      await expectLater(
        WindowsUpdateSource(data.client()).fetchLatest(),
        rejected,
      );
      expect(data.requests, hasLength(2));
    }
  });

  test('清单同长度篡改、截断、超长均失败，手动线路不会切换', () async {
    final data = _Release();
    for (final bytes in [
      utf8.encode(utf8.decode(data.manifest).replaceFirst('1.9.0', '9.9.0')),
      data.manifest.sublist(1),
      [...data.manifest, 32],
    ]) {
      final source = WindowsUpdateSource(
        data.client(asset: (_) => http.Response.bytes(bytes, 200)),
        route: UpdateRoute.ipv6,
      );
      await expectLater(source.fetchLatest(), rejected);
    }
    expect(
      data.requests.map((url) => url.host),
      List.filled(3, [
        'api.github.com',
        'v6.gh-proxy.org',
      ]).expand((pair) => pair),
    );
  });

  testWidgets('API 请求超时会终止，且不会转到镜像', (tester) async {
    final pending = Completer<http.Response>();
    var calls = 0;
    final source = WindowsUpdateSource(
      MockClient((request) {
        calls++;
        return pending.future;
      }),
    );
    final result = expectLater(
      source.fetchLatest(),
      throwsA(isA<TimeoutException>()),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 16));
    await result;
    expect(calls, 1);
  });

  test('没有 Content-Length 时仍按实际字节数拒绝超长或截断的清单', () async {
    final data = _Release();
    for (final chunks in [
      [
        data.manifest,
        [0],
      ],
      [data.manifest.sublist(1)],
    ]) {
      final client = MockClient.streaming((request, _) async {
        final body = request.url.toString() == _api
            ? [_json(data.release)]
            : chunks;
        return http.StreamedResponse(Stream.fromIterable(body), 200);
      });
      final source = WindowsUpdateSource(client, route: null);
      await expectLater(source.fetchLatest(), rejected);
    }
  });

  test('拒绝明文、伪装主机、非标准端口和无限跳转', () async {
    const storage = 'release-assets.githubusercontent.com';
    for (final location in [
      'http://$storage/file',
      'https://$storage.example.com/file',
      'https://foo@$storage/file',
      'https://$storage:444/file',
      'https://github.com/other/newclass/releases/download/windows-stable/$_exe',
      'https://$storage/file',
    ]) {
      final data = _Release();
      final source = WindowsUpdateSource(
        data.client(
          asset: (_) => http.Response('', 302, headers: {'location': location}),
        ),
        route: null,
      );
      await expectLater(source.fetchLatest(), rejected);
      expect(
        data.requests,
        hasLength(location == 'https://$storage/file' ? 4 : 2),
      );
    }
  });

  test('四条镜像均失败时直连 GitHub，重试安装包并校验磁盘内容', () async {
    final data = _Release();
    const storage = 'https://release-assets.githubusercontent.com/file?sig=123';
    final source = WindowsUpdateSource(
      data.client(
        asset: (url) {
          if (url.host == 'github.com') {
            return http.Response('', 302, headers: {'location': storage});
          }
          if (url.toString() == storage) {
            return http.Response.bytes(data.manifest, 200);
          }
          if (url.path.endsWith(_exe)) {
            return http.Response.bytes(
              url.host == 'v4.gh-proxy.org' ? _body.reversed.toList() : _body,
              200,
            );
          }
          return http.Response('stale', 200);
        },
      ),
    );
    final latest = await source.fetchLatest();
    final progress = <int>[];
    final file = await source.download(
      latest,
      onProgress: (_, received, _) => progress.add(received),
    );
    addTearDown(() => file.parent.delete(recursive: true));
    expect(file.uri.pathSegments.last, _exe);
    expect(await file.readAsBytes(), _body);
    expect(progress.last, _body.length);
    expect(data.requests.map((url) => url.host), [
      'api.github.com',
      'v4.gh-proxy.org',
      'gh-proxy.org',
      'v6.gh-proxy.org',
      'cdn.gh-proxy.org',
      'github.com',
      'release-assets.githubusercontent.com',
      'v4.gh-proxy.org',
      'gh-proxy.org',
    ]);
  });

  test('安装包损坏或取消下载均不交付文件', () async {
    for (final cancel in [false, true]) {
      final data = _Release();
      final source = WindowsUpdateSource(
        data.client(
          asset: (url) => http.Response.bytes(
            url.path.endsWith(_exe)
                ? (cancel ? _body : _body.reversed.toList())
                : data.manifest,
            200,
          ),
        ),
        route: cancel ? UpdateRoute.automatic : null,
      );
      final latest = await source.fetchLatest();
      await expectLater(
        source.download(
          latest,
          onProgress: (_, received, _) {
            if (cancel && received > 0) source.cancel();
          },
        ),
        rejected,
      );
      expect(data.requests, hasLength(3));
    }
  });

  testWidgets('自动检查失败静默且跨启动每天一次，手动检查提示还没有正式版', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      expectSync(call.method, 'version');
      return '1.9.0+39';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: WindowsUpdatePreferences())),
    );
    expect(find.byType(ListTile), findsNothing);
    final context = tester.element(find.byType(Scaffold));
    var requests = 0;
    WindowsUpdate start() {
      final update = WindowsUpdate(
        prefs,
        client: MockClient((request) async {
          requests++;
          return http.Response('', 404);
        }),
      );
      addTearDown(update.dispose);
      return update;
    }

    final first = start();
    await tester.runAsync(() => first.check(context, automatic: true));
    await tester.pumpAndSettle();
    expect(first.busy, isFalse);
    final update = start();
    await update.check(context, automatic: true);
    await tester.pump();
    expect(requests, 1);
    expect(find.byType(SnackBar), findsNothing);
    await tester.runAsync(() => update.check(context));
    await tester.pumpAndSettle();
    expect(update.busy, isFalse);
    expect(requests, 2);
    expect(find.text('暂时还没有 Windows 正式版'), findsOneWidget);
  });

  testWidgets('关闭自动检查仍可手动直连并查看日志，确认前不下载安装包', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final data = _Release();
    final update = WindowsUpdate(prefs, client: data.client());
    addTearDown(update.dispose);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      expectSync(call.method, 'version');
      return '1.9.0+39';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: update,
        child: const MaterialApp(
          home: Scaffold(body: WindowsUpdatePreferences()),
        ),
      ),
    );
    await tester.tap(find.text('自动检查更新'));
    await tester.pumpAndSettle();
    await update.check(tester.element(find.byType(Scaffold)), automatic: true);
    expect(data.requests, isEmpty);
    await tester.tap(find.text('更新线路'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('GitHub 直连'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      tester.widget<ListTile>(find.widgetWithText(ListTile, '检查更新')).onTap!();
      for (var i = 0; i < 100 && data.requests.length < 2; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
    });
    await tester.pumpAndSettle();
    expect(find.text('发现新版本 1.9.0+40'), findsOneWidget);
    expect(find.text('修复桌面课表'), findsOneWidget);
    expect(find.text('下载并安装'), findsOneWidget);
    await tester.tap(find.text('稍后'));
    await tester.pumpAndSettle();
    expect(data.requests.map((url) => url.toString()), [
      _api,
      '$_download/windows.json',
    ]);
  });
}
