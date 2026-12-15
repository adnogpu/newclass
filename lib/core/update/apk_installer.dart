import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../data/update_service.dart';

/// A snapshot of the native job. No subscription owns the work or its lifetime.
class UpdateDownload {
  const UpdateDownload(
    this.info,
    this.state,
    this.received,
    this.speed,
    this.host,
    this.error,
    this.route,
  );

  final UpdateInfo info;
  final String state;
  final int received;
  final int speed;
  final String host;
  final String error;
  final UpdateRoute route;

  bool get active =>
      const {'queued', 'downloading', 'retrying', 'verifying'}.contains(state);
  bool get ready => state == 'ready';
  double get progress => (received / info.size).clamp(0, 1);
  int? get remainingSeconds => speed > 0 && received < info.size
      ? ((info.size - received) / speed).ceil()
      : null;

  factory UpdateDownload.fromMap(Map<String, dynamic> map) => UpdateDownload(
    UpdateInfo.fromJson(map),
    map['state'] as String,
    map['received'] as int? ?? 0,
    map['speed'] as int? ?? 0,
    map['host'] as String? ?? '',
    map['error'] as String? ?? '',
    UpdateRoute.parse(map['route'] as String?),
  );
}

abstract final class ApkInstaller {
  static const _channel = MethodChannel('newclass/native');
  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<UpdateDownload?> status() async {
    if (!supported) return null;
    try {
      final map = await _channel.invokeMapMethod<String, dynamic>(
        'updateStatus',
      );
      if (map == null || map.isEmpty) return null;
      return UpdateDownload.fromMap(map);
    } on MissingPluginException {
      return null;
    }
  }

  static Future<void> _invoke(String name, [Map<String, dynamic>? args]) async {
    if (!supported) throw const UpdateException('当前设备不支持应用内安装');
    try {
      await _channel.invokeMethod<void>(name, args);
    } on PlatformException catch (e) {
      throw UpdateException(e.message ?? '更新操作失败');
    }
  }

  static Future<void> start(UpdateInfo info, UpdateRoute route) =>
      _invoke('startUpdate', {
        'versionName': info.versionName,
        'versionCode': info.versionCode,
        'sha256': info.sha256,
        'size': info.size,
        'apk': info.apk,
        'route': route.host,
      });
  static Future<void> cancel(UpdateInfo info) =>
      _invoke('cancelUpdate', {'sha256': info.sha256});
  static Future<void> install(UpdateInfo info) =>
      _invoke('installApk', {'sha256': info.sha256});
  static Future<void> clear() => _invoke('clearUpdate');
}
