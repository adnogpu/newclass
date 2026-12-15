import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// Native copies each selection to `filesDir/task_images/<UUID>.<ext>`.
/// Only the basename is persisted. Never follow links or traverse subdirectories.
class TaskImages {
  TaskImages({this.supportDirectory});

  final Directory? supportDirectory;
  final _drafts = <String>{};
  int _picking = 0;
  static const _channel = MethodChannel('newclass/native');
  static final _name = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\.(?:jpg|png|webp|gif|heic)$',
  );

  bool get supported =>
      !kIsWeb && (supportDirectory != null || Platform.isAndroid);
  static bool valid(String name) => _name.hasMatch(name);

  Future<Directory?> _directory() async {
    if (!supported) return null;
    final root = supportDirectory ?? await getApplicationSupportDirectory();
    final dir = Directory.fromUri(root.uri.resolve('task_images'));
    return await FileSystemEntity.type(dir.path, followLinks: false) ==
            FileSystemEntityType.directory
        ? dir
        : null;
  }

  Future<File?> _file(String name) async {
    if (!valid(name)) return null;
    final dir = await _directory();
    if (dir == null) return null;
    final file = File.fromUri(dir.uri.resolve(name));
    return await FileSystemEntity.type(file.path, followLinks: false) ==
            FileSystemEntityType.file
        ? file
        : null;
  }

  Future<String?> pick() async {
    _picking++;
    try {
      final path = await _channel.invokeMethod<String>('pickTaskImage');
      if (path == null) return null;
      final name = File(path).uri.pathSegments.last;
      final file = await _file(name);
      if (file == null || file.path != path) {
        throw const FormatException('图片路径无效');
      }
      _drafts.add(name);
      return name;
    } finally {
      _picking--;
    }
  }

  Future<Uint8List?> read(String name) async {
    try {
      final file = await _file(name);
      return await file?.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  void release(Iterable<String> names) => _drafts.removeAll(names);

  // Call under the same cache lock as task writes, with references from all
  // accounts and archives. A failed cleanup is retried on the next sync.
  Future<void> clean(Set<String> referenced) async {
    try {
      final dir = await _directory();
      if (dir == null) return;
      await for (final entry in dir.list(followLinks: false)) {
        if (entry is! File) continue;
        final name = entry.uri.pathSegments.last;
        if (!valid(name) ||
            referenced.contains(name) ||
            _drafts.contains(name) ||
            _picking > 0) {
          continue;
        }
        await entry.delete();
      }
    } catch (_) {
      // Never surface a private path or roll back a successful task edit.
    }
  }
}
