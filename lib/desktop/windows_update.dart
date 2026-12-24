import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/update/update_settings.dart';
import '../data/update_service.dart';

const _repo = 'adnogpu/newclass';
const _tag = 'windows-stable';
const _manifest = 'windows.json';
const _installer = 'NewClass-Setup-x64.exe';
const _pendingCleanup = 'desktop.update.installer';
const _releaseUrl = 'https://github.com/$_repo/releases';
final _api = Uri.https('api.github.com', '/repos/$_repo/releases/tags/$_tag');
final _version = RegExp(
  r'^(0|[1-9]\d{0,8})\.(0|[1-9]\d{0,8})\.(0|[1-9]\d{0,8})$',
);
final _hex = RegExp(r'^[0-9a-fA-F]{64}$');
const _invalid = UpdateException('Windows 正式版信息无效，请稍后重试');
const _mismatch = UpdateException('更新文件大小或 SHA-256 校验失败，请更换线路');

class _Asset {
  const _Asset(this.name, this.size, this.digest);

  final String name;
  final int size;
  final String digest;
  Uri get url => Uri.parse('$_releaseUrl/download/$_tag/$name');

  static _Asset read(List<dynamic> assets, String name, int limit) {
    final matches = assets.whereType<Map>().where((a) => a['name'] == name);
    if (matches.length != 1) throw _invalid;
    final asset = matches.single;
    final size = asset['size'];
    final digest = asset['digest'];
    if (asset['state'] != 'uploaded' ||
        size is! int ||
        size <= 0 ||
        size > limit ||
        digest is! String ||
        !digest.startsWith('sha256:') ||
        !_hex.hasMatch(digest.substring(7))) {
      throw _invalid;
    }
    final result = _Asset(name, size, digest.substring(7).toLowerCase());
    if (asset.containsKey('browser_download_url') &&
        asset['browser_download_url'] != result.url.toString()) {
      throw _invalid;
    }
    return result;
  }
}

class WindowsRelease {
  const WindowsRelease._(
    this.versionName,
    this.versionCode,
    this.notes,
    this.publishedAt,
    this._package,
  );

  final String versionName;
  final int versionCode;
  final String notes;
  final DateTime publishedAt;
  final _Asset _package;
  int get size => _package.size;
  String get version => '$versionName+$versionCode';

  static WindowsRelease _parse(List<int> bytes, _Asset package) {
    final data = jsonDecode(utf8.decode(bytes));
    if (data is! Map) throw _invalid;
    final name = data['versionName'];
    final code = data['versionCode'];
    final notes = data['notes'];
    final date = data['publishedAt'];
    final published = date is String ? DateTime.tryParse(date) : null;
    final digest = data['sha256'];
    if (name is! String ||
        !_version.hasMatch(name) ||
        code is! int ||
        code <= 0 ||
        code > 2147483647 ||
        notes is! String ||
        published == null ||
        digest is! String ||
        !_hex.hasMatch(digest) ||
        data['size'] is! int) {
      throw _invalid;
    }
    if (digest.toLowerCase() != package.digest ||
        data['size'] != package.size) {
      throw _mismatch;
    }
    return WindowsRelease._(name, code, notes.trim(), published, package);
  }

  bool newerThan(String? current) {
    final parts = current?.split('+');
    if (parts == null ||
        parts.length != 2 ||
        !_version.hasMatch(parts.first) ||
        !RegExp(r'^\d{1,10}$').hasMatch(parts.last)) {
      throw const UpdateException('无法读取当前 Windows 版本');
    }
    final order = UpdateService.compareVersionNames(versionName, parts.first);
    return order > 0 || (order == 0 && versionCode > int.parse(parts.last));
  }
}

// One check and its optional download share the same GitHub release snapshot.
class WindowsUpdateSource {
  WindowsUpdateSource(this._client, {this.route = UpdateRoute.automatic});

  final http.Client _client;
  final UpdateRoute? route; // null selects GitHub directly.
  final _cancel = Completer<void>();
  static const _timeout = Duration(seconds: 15);
  static const _metadataLimit = 1024 * 1024;

  void cancel() {
    if (!_cancel.isCompleted) _cancel.complete();
  }

  void _checkActive() {
    if (_cancel.isCompleted) throw const UpdateException('已取消更新');
  }

  // Never follow an API redirect. Asset URLs are constructed locally and may
  // redirect only to the canonical download or GitHub's signed asset storage.
  bool _allowed(Uri url, _Asset asset) =>
      url == asset.url ||
      (url.scheme == 'https' &&
          url.port == 443 &&
          url.userInfo.isEmpty &&
          !url.hasFragment &&
          const {
            'release-assets.githubusercontent.com',
            'objects.githubusercontent.com',
          }.contains(url.host));

  Stream<List<int>> _read(Uri url, {_Asset? asset}) async* {
    final abort = Completer<void>();
    final elapsed = Stopwatch()..start();
    final limit = asset?.size ?? _metadataLimit;
    final deadline = asset?.name == _installer
        ? const Duration(minutes: 30)
        : const Duration(seconds: 30);
    try {
      for (var redirects = 0; ; redirects++) {
        _checkActive();
        final request =
            http.AbortableRequest(
                'GET',
                url,
                abortTrigger: Future.any([abort.future, _cancel.future]),
              )
              ..followRedirects = false
              ..headers.addAll({
                'User-Agent': 'NewClass-Windows',
                'Accept': asset == null ? 'application/vnd.github+json' : '*/*',
                'Accept-Encoding': 'identity',
                'Cache-Control': 'no-cache',
              });
        final response = await _client.send(request).timeout(_timeout);
        final status = response.statusCode;
        final length = response.contentLength;
        if (status != 200 ||
            (length != null &&
                (length > limit || (asset != null && length != limit)))) {
          await response.stream.listen(null).cancel();
          if (asset == null && status == 404) {
            throw const UpdateException('暂时还没有 Windows 正式版');
          }
          if (status == 200) throw _mismatch;
          final location = response.headers['location'];
          if (asset != null &&
              redirects < 2 &&
              location != null &&
              const {301, 302, 303, 307, 308}.contains(status)) {
            final next = Uri.tryParse(location);
            if (next != null && _allowed(next, asset)) {
              url = next;
              continue;
            }
          }
          throw const UpdateException('无法获取更新文件，请稍后重试');
        }
        var received = 0;
        await for (final chunk in response.stream.timeout(_timeout)) {
          _checkActive();
          if (elapsed.elapsed > deadline) throw TimeoutException('下载超时');
          received += chunk.length;
          if (received > limit) throw _mismatch;
          yield chunk;
        }
        _checkActive();
        if (asset != null && received != limit) throw _mismatch;
        return;
      }
    } finally {
      abort.complete();
    }
  }

  Future<T> _fetch<T>(_Asset asset, Future<T> Function(Uri) read) async {
    final urls = [
      if (route != null)
        for (final candidate in route!.candidates)
          Uri.https(candidate.host, '/${asset.url}'),
      if (route == null || route == UpdateRoute.automatic) asset.url,
    ];
    for (final url in urls) {
      _checkActive();
      try {
        return await read(url);
      } on FileSystemException {
        rethrow;
      } on Exception {
        _checkActive();
        if (url == urls.last) rethrow;
      }
    }
    throw _invalid;
  }

  Future<Uint8List> _bytes(Uri url, {_Asset? asset}) async {
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in _read(url, asset: asset)) {
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  }

  Future<WindowsRelease> fetchLatest() async {
    final release = jsonDecode(utf8.decode(await _bytes(_api)));
    if (release is! Map ||
        release['tag_name'] != _tag ||
        release['draft'] != false ||
        release['prerelease'] != false ||
        (release.containsKey('html_url') &&
            release['html_url'] != '$_releaseUrl/tag/$_tag') ||
        release['assets'] is! List) {
      throw _invalid;
    }
    final assets = release['assets'] as List;
    final manifest = _Asset.read(assets, _manifest, _metadataLimit);
    final package = _Asset.read(assets, _installer, 1024 * 1024 * 1024);
    final bytes = await _fetch(manifest, (url) async {
      final bytes = await _bytes(url, asset: manifest);
      if (sha256.convert(bytes).toString() != manifest.digest) throw _mismatch;
      return bytes;
    });
    return WindowsRelease._parse(bytes, package);
  }

  Future<File> download(
    WindowsRelease release, {
    required void Function(String host, int received, double speed) onProgress,
  }) async {
    _checkActive();
    final package = release._package;
    final dir = await Directory.systemTemp.createTemp('NewClass-');
    final file = File('${dir.path}${Platform.pathSeparator}$_installer.part');
    try {
      await _fetch(package, (url) async {
        final timer = Stopwatch()..start();
        var received = 0;
        onProgress(url.host, 0, 0);
        final output = await file.open(mode: FileMode.write);
        try {
          await for (final chunk in _read(url, asset: package)) {
            await output.writeFrom(chunk);
            received += chunk.length;
            onProgress(
              url.host,
              received,
              received * 1000 / (timer.elapsedMilliseconds + 1),
            );
          }
        } finally {
          await output.close();
        }
        _checkActive();
        final hash = await sha256.bind(file.openRead()).single;
        if (await file.length() != package.size ||
            hash.toString() != package.digest) {
          throw _mismatch;
        }
      });
      _checkActive();
      return await file.rename(
        '${dir.path}${Platform.pathSeparator}$_installer',
      );
    } catch (_) {
      await dir.delete(recursive: true);
      rethrow;
    }
  }
}

const _desktop = MethodChannel('newclass/desktop');
String _label(UpdateRoute? route) => route?.label ?? 'GitHub 直连';

class WindowsUpdate extends ChangeNotifier {
  WindowsUpdate(this._prefs, {http.Client? client})
    : _client = client ?? http.Client(),
      _settings = UpdateSettings(_prefs) {
    UpdateSettings.changes.addListener(notifyListeners);
    final previous = _prefs.getStringList(_pendingCleanup);
    if (previous != null) unawaited(_cleanInstaller(previous));
  }

  final SharedPreferences _prefs;
  final http.Client _client;
  final UpdateSettings _settings;
  WindowsUpdateSource? _active;
  bool _closed = false;
  bool get busy => _active != null;
  UpdateRoute? get _route =>
      _prefs.getBool('desktop.update.direct') == true ? null : _settings.route;

  // Only remove our verified, fixed-name download in a direct child of Temp.
  // The installer can still be running briefly when it relaunches the app.
  Future<void> _cleanInstaller(List<String> record) async {
    if (record.length != 2 ||
        !RegExp(r'^NewClass-[a-zA-Z0-9_-]+$').hasMatch(record.first) ||
        !_hex.hasMatch(record.last)) {
      return;
    }
    final directory = Directory.fromUri(
      Directory.systemTemp.uri.resolve('${record.first}/'),
    );
    final file = File.fromUri(directory.uri.resolve(_installer));
    try {
      if (await FileSystemEntity.type(directory.path, followLinks: false) ==
              FileSystemEntityType.directory &&
          await FileSystemEntity.type(file.path, followLinks: false) ==
              FileSystemEntityType.file &&
          (await sha256.bind(file.openRead()).single).toString() ==
              record.last) {
        await file.delete();
        if (await directory.list().isEmpty) await directory.delete();
      }
      if (_prefs.getStringList(_pendingCleanup)?.firstOrNull == record.first) {
        await _prefs.remove(_pendingCleanup);
      }
    } on Exception {
      // A locked installer can be removed on the next launch.
    }
  }

  Future<void> _chooseRoute(BuildContext context) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('更新线路'),
        children: [
          for (final route in [...UpdateRoute.values, null])
            ListTile(
              title: Text(_label(route)),
              subtitle: route == UpdateRoute.automatic
                  ? const Text('依次尝试四条加速线路和 GitHub 直连')
                  : null,
              trailing: route == _route
                  ? const Icon(Icons.check_rounded)
                  : null,
              onTap: () => Navigator.pop(context, route?.host ?? 'github.com'),
            ),
        ],
      ),
    );
    if (choice == null || _closed) return;
    await _prefs.setBool('desktop.update.direct', choice == 'github.com');
    if (choice != 'github.com') {
      await _settings.select(UpdateRoute.parse(choice));
    } else if (!_closed) {
      notifyListeners();
    }
  }

  Future<void> check(
    BuildContext context, {
    bool automatic = false,
    bool Function()? canPresent,
  }) async {
    if (_closed ||
        busy ||
        !context.mounted ||
        (automatic && !_settings.automatic)) {
      return;
    }
    final today = DateTime.now().toIso8601String().split('T').first;
    const dayKey = 'desktop.update.lastCheck';
    if (automatic && _prefs.getString(dayKey) == today) return;
    final source = WindowsUpdateSource(_client, route: _route);
    _active = source;
    notifyListeners();
    void message(String text) {
      if (automatic || _closed || !context.mounted) return;
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(text)));
    }

    try {
      // Record the attempt before I/O so repeated launches after a failure stay quiet.
      if (automatic && !await _prefs.setString(dayKey, today)) return;
      final current = await _desktop.invokeMethod<String>('version');
      final release = await source.fetchLatest();
      if (_closed || !context.mounted || (automatic && !_settings.automatic)) {
        return;
      }
      if (!release.newerThan(current)) {
        message('当前已是最新版本 $current');
        return;
      }
      if (canPresent?.call() == false) {
        if (automatic) await _prefs.remove(dayKey);
        return;
      }
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _UpdateDialog(source, release, current!, _prefs),
      );
    } catch (error) {
      message(error is UpdateException ? error.message : '检查更新失败，请稍后重试');
    } finally {
      source.cancel();
      _active = null;
      if (!_closed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _closed = true;
    UpdateSettings.changes.removeListener(notifyListeners);
    _active?.cancel();
    _client.close();
    super.dispose();
  }
}

class WindowsUpdatePreferences extends StatelessWidget {
  const WindowsUpdatePreferences({super.key});

  @override
  Widget build(BuildContext context) {
    final update = context.watch<WindowsUpdate?>();
    if (update == null) return const SizedBox.shrink();
    return Column(
      children: [
        ListTile(
          leading: const Icon(Icons.system_update_alt_rounded),
          title: Text(update.busy ? '正在检查更新…' : '检查更新'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: update.busy ? null : () => update.check(context),
        ),
        SwitchListTile(
          title: const Text('自动检查更新'),
          subtitle: const Text('启动时每天最多检查一次'),
          value: update._settings.automatic,
          onChanged: update._settings.setAutomatic,
        ),
        ListTile(
          title: const Text('更新线路'),
          subtitle: Text(_label(update._route)),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: update.busy ? null : () => update._chooseRoute(context),
        ),
      ],
    );
  }
}

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog(
    this.source,
    this.release,
    this.current,
    this.preferences,
  );
  final SharedPreferences preferences;
  final WindowsUpdateSource source;
  final WindowsRelease release;
  final String current;

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  bool _downloading = false;
  bool _launching = false;
  int _received = 0;
  double _speed = 0;
  String _host = '';
  String? _error;

  void _progress(String host, int received, double speed) {
    if (!mounted) return;
    setState(() {
      _host = host;
      _received = received;
      _speed = speed;
    });
  }

  Future<void> _install() async {
    if (_downloading) return;
    setState(() {
      _downloading = true;
      _error = null;
    });
    File? installer;
    var started = false;
    try {
      installer = await widget.source.download(
        widget.release,
        onProgress: _progress,
      );
      if (!mounted || widget.source._cancel.isCompleted) return;
      setState(() => _launching = true);
      await widget.preferences.setStringList(_pendingCleanup, [
        installer.uri.pathSegments.reversed.elementAt(1),
        widget.release._package.digest,
      ]);
      if (!mounted || widget.source._cancel.isCompleted) return;
      await Process.start(installer.path, [
        '--update',
        '--target',
        File(Platform.resolvedExecutable).parent.path,
        '--wait-pid',
        '$pid',
      ], mode: ProcessStartMode.detached);
      started = true;
      await _desktop.invokeMethod<void>('quit');
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (!mounted || widget.source._cancel.isCompleted) return;
      setState(() {
        _error = started
            ? '安装程序已启动，请从托盘退出 NewClass 以完成更新'
            : _launching
            ? '无法启动安装程序，请稍后重试'
            : error is UpdateException
            ? error.message
            : '下载失败，请检查网络或更换线路';
        _launching = false;
        _downloading = false;
      });
    } finally {
      if (!started && installer != null) {
        try {
          await installer.parent.delete(recursive: true);
        } on FileSystemException {
          // Windows may still hold a handle to the temporary file.
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final release = widget.release;
    final date = release.publishedAt
        .toLocal()
        .toIso8601String()
        .split('T')
        .first;
    final size = (release.size / 1048576).toStringAsFixed(1);
    final progress = _received / release.size;
    final rate = _speed >= 1048576
        ? '${(_speed / 1048576).toStringAsFixed(1)} MB/s'
        : '${(_speed / 1024).round()} KB/s';
    return PopScope(
      canPop: !_downloading,
      child: AlertDialog(
        title: Text('发现新版本 ${release.version}'),
        scrollable: true,
        content: SizedBox(
          width: 420,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('当前版本 ${widget.current} · $date · $size MB'),
              const SizedBox(height: 16),
              if (!_downloading && _error == null) ...[
                Text('更新日志', style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 6),
                Text(release.notes.isEmpty ? '本次更新未提供日志' : release.notes),
                const SizedBox(height: 16),
              ],
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                )
              else if (_downloading) ...[
                LinearProgressIndicator(value: progress),
                const SizedBox(height: 8),
                Text(
                  _launching
                      ? '正在启动安装程序…'
                      : progress == 1
                      ? '正在校验安装包…'
                      : '$_host · ${(progress * 100).toStringAsFixed(1)}% · $rate',
                ),
              ] else
                const Text('下载并校验成功后，NewClass 将退出并开始安装。'),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _launching
                ? null
                : () {
                    widget.source.cancel();
                    Navigator.pop(context);
                  },
            child: Text(
              _downloading
                  ? '取消下载'
                  : _error == null
                  ? '稍后'
                  : '关闭',
            ),
          ),
          if (!_downloading && _error == null)
            FilledButton(onPressed: _install, child: const Text('下载并安装')),
        ],
      ),
    );
  }
}
