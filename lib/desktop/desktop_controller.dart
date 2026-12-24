import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/models/course.dart';
import '../core/schedule/today_agenda.dart';
import '../core/storage/settings_store.dart';

enum MiniLayout {
  bar('极简条形', Icons.view_stream_outlined),
  card('课程卡片', Icons.picture_in_picture_alt_rounded),
  week('整周课表', Icons.calendar_view_week_rounded);

  const MiniLayout(this.label, this.icon);
  final String label;
  final IconData icon;
}

enum MiniOption {
  locked('锁定位置'),
  snap('贴近屏幕边缘时吸附'),
  autoHide('其他应用全屏时隐藏'),
  blur('背景模糊'),
  embed('小窗置底');

  const MiniOption(this.label);
  final String label;
}

class DesktopController extends ChangeNotifier with WidgetsBindingObserver {
  DesktopController(
    this._prefs, {
    this.now = DateTime.now,
    bool startMini = false,
  }) : mini = startMini;

  static DesktopController? maybeOf(BuildContext context) =>
      context.read<DesktopController?>();

  static const _channel = MethodChannel('newclass/desktop');
  final SharedPreferences _prefs;
  final DateTime Function() now;
  final syncRequest = ValueNotifier(0);
  final electricityRequest = ValueNotifier(0);
  final courseRequest = ValueNotifier<({Course course, int week})?>(null);
  late bool closeToTray = _prefs.getBool('desktop.tray') ?? false;
  late bool startup = _prefs.getBool('desktop.startup') ?? false;
  late bool startupMini = _prefs.getBool('desktop.startupMini') ?? false;
  late bool topmost = _prefs.getBool('desktop.topmost') ?? false;
  late double scale = (_prefs.getDouble('desktop.scale') ?? 1).clamp(.85, 1.3);
  late MiniLayout layout =
      MiniLayout.values.asNameMap()[_prefs.getString('desktop.layout')] ??
      MiniLayout.card;
  late final options = {
    for (final option in MiniOption.values)
      option:
          _prefs.getBool('desktop.${option.name}') ??
          (option == MiniOption.snap),
  };
  late double opacity = (_prefs.getDouble('desktop.opacity') ?? 1).clamp(
    .4,
    1.0,
  );
  late int radius = (_prefs.getInt('desktop.radius') ?? 16).clamp(0, 24);
  late String palette = _prefs.getString('desktop.palette') ?? '';
  bool passThrough = false;
  SettingsStore? _store;
  VoidCallback? showSettings, showElectricity, checkUpdates, onMainRestored;
  Timer? _trayTimer;
  String? _lastSummary;

  void bind(SettingsStore store) {
    _store?.removeListener(_updateSummary);
    _store = store;
    store.addListener(_updateSummary);
  }

  void _updateSummary() {
    if (!_connected || _closed) return;
    final stamp = now();
    final store = _store;
    final schedule = store?.schedule, start = store?.semesterStart;
    String summary = 'NewClass';
    bool countingDown = false;
    if (store?.isConfigured == true && schedule != null && start != null) {
      final agenda = TodayAgenda(
        schedule: schedule,
        semesterStart: start,
        now: stamp,
      );
      final current = agenda.focus;
      countingDown = current != null;
      final lesson = current ?? agenda.nextClass;
      if (lesson == null) {
        summary = '暂无后续课程';
      } else {
        final label = current == null
            ? '${agenda.nextClassDate!.month}月${agenda.nextClassDate!.day}日'
            : current.status == LessonStatus.active
            ? '上课中'
            : '下一节';
        final minutes = lesson.minutesLeft;
        final time = minutes == null
            ? lesson.course.timeRange
            : '$minutes 分钟后${lesson.status == LessonStatus.active ? '下' : '上'}课';
        summary = '$label · ${lesson.course.name}  ${lesson.course.room}  $time'
            .replaceAll(RegExp(r'[\x00-\x1f&]'), ' ');
      }
    }
    if (summary != _lastSummary) {
      _lastSummary = summary;
      _sendStatus();
    }
    _trayTimer?.cancel();
    // An idle tray with only a future date has nothing to count down today.
    if (_inTray && !countingDown) {
      if (schedule == null || start == null) return;
      final midnight = DateTime(stamp.year, stamp.month, stamp.day + 1);
      _trayTimer = Timer(midnight.difference(stamp), _onMinute);
    } else {
      _trayTimer = Timer(
        Duration(milliseconds: 60000 - stamp.second * 1000 - stamp.millisecond),
        _onMinute,
      );
    }
  }

  void _sendStatus() {
    if (!_connected || _closed) return;
    unawaited(
      _channel
          .invokeMethod<void>('status', {
            'summary': _lastSummary ?? 'NewClass',
            'topmost': topmost,
            'passThrough': passThrough,
            'startup': startup,
          })
          .catchError((_) {}),
    );
  }

  bool mini;
  bool _hidden = false;
  bool _inTray = false;
  Timer? _releaseImages;
  final minute = ValueNotifier(0);
  bool expanded = false;
  bool busy = false;
  bool _closed = false;
  bool _connected = false;
  late bool Function() canSwitch;
  late VoidCallback showWeek;
  late void Function(String) message;

  // The tray keeps time while hidden. Only visible views need a repaint.
  void _onMinute() {
    if (_closed) return;
    _updateSummary();
    if (!_hidden && !_inTray) minute.value++;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final hidden =
        state == AppLifecycleState.hidden || state == AppLifecycleState.paused;
    if (_hidden == hidden) return;
    _hidden = hidden;
    if (!_hidden) _onMinute();
  }

  Future<void> connect() async {
    if (_closed || _connected) return;
    _connected = true;
    WidgetsBinding.instance.addObserver(this);
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'trayHidden':
          _inTray = true;
          _updateSummary();
          _releaseImages?.cancel();
          _releaseImages = Timer(const Duration(seconds: 3), () {
            // Drop unreferenced images only, never an active editor or route.
            if (_inTray && !_closed) {
              PaintingBinding.instance.imageCache.clear();
            }
          });
        case 'trayShown':
          if (_inTray) {
            _inTray = false;
            _releaseImages?.cancel();
            _onMinute();
          }
        case 'main':
          if (mini) await toggleMini();
        case 'mini':
          if (!mini) await toggleMini();
        case 'bar':
        case 'card':
        case 'week':
          if (mini) await chooseLayout(MiniLayout.values.byName(call.method));
        case 'pin':
          if (mini) {
            await pin();
          } else if (canSwitch()) {
            await _mode(true, false, !topmost);
          }
        case 'passThrough':
          if (mini) await changePassThrough(!passThrough);
        case 'startup':
          await configure(launch: !startup);
        case 'settings':
        case 'electricity':
        case 'update':
          if (mini) await toggleMini();
          if (_closed || mini) return;
          if (call.method == 'update') {
            checkUpdates?.call();
          } else if (canSwitch()) {
            if (call.method == 'settings') {
              showSettings?.call();
            } else {
              showElectricity?.call();
              electricityRequest.value++;
            }
          }
        case 'sync':
          if (mini) await toggleMini();
          if (!mini && canSwitch()) {
            showWeek();
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!_closed && canSwitch()) syncRequest.value++;
            });
            WidgetsBinding.instance.scheduleFrame();
          }
      }
    });
    try {
      final startSmall = await _channel.invokeMethod<bool>('ready');
      if (_closed) return;
      _updateSummary();
      await _channel.invokeMethod<void>('configure', {
        'closeToTray': closeToTray,
      });
      if (!_closed && (startSmall == true || mini)) {
        await _mode(startSmall == true && canSwitch(), false, topmost);
      }
    } on Exception {
      if (!_closed) message('桌面服务不可用，仍可查看课表');
    }
  }

  Future<void> _change(Future<void> Function() action) async {
    if (busy || _closed) return;
    busy = true;
    notifyListeners();
    try {
      await action();
    } on Exception {
      if (!_closed) message('未能完成桌面操作，请重试');
    } finally {
      _sendStatus();
      busy = false;
      if (!_closed) notifyListeners();
    }
  }

  Future<void> _save(String key, bool value) async {
    if (!await _prefs.setBool('desktop.$key', value)) {
      throw Exception('保存失败');
    }
  }

  Future<void> configure({bool? tray, bool? launch, bool? small}) =>
      _change(() async {
        await _channel.invokeMethod<void>('configure', {
          'closeToTray': tray ?? closeToTray,
          if (launch != null || small != null) ...{
            'startup': launch ?? startup,
            'startupMini': small ?? startupMini,
          },
        });
        if (tray != null) await _save('tray', closeToTray = tray);
        if (launch != null) await _save('startup', startup = launch);
        if (small != null) await _save('startupMini', startupMini = small);
      });

  Future<void> resizeText(double value) => _change(() async {
    if (await _prefs.setDouble('desktop.scale', value)) {
      scale = value;
    } else {
      throw Exception('保存失败');
    }
  });

  Future<void> chooseLayout(MiniLayout next) => _change(() async {
    if (mini) await _applyMode(true, false, topmost, next, false);
    layout = next;
    expanded = false;
    passThrough = false;
    if (!await _prefs.setString('desktop.layout', next.name)) throw Exception();
  });

  Future<void> _refreshMiniWindow() async {
    if (mini) await _applyMode(true, expanded, topmost, layout, passThrough);
  }

  Future<void> setOption(MiniOption key, bool enabled) => _change(() async {
    await _save(key.name, enabled);
    options[key] = enabled;
    if (key == MiniOption.embed && enabled) {
      await _save('topmost', topmost = false);
    }
    await _refreshMiniWindow();
  });
  Future<void> setOpacity(double value) => _change(() async {
    if (!await _prefs.setDouble('desktop.opacity', value.clamp(.4, 1.0))) {
      throw Exception();
    }
    opacity = value.clamp(.4, 1.0);
    await _refreshMiniWindow();
  });
  Future<void> setRadius(int value) => _change(() async {
    if (!await _prefs.setInt('desktop.radius', value.clamp(0, 24))) {
      throw Exception();
    }
    radius = value.clamp(0, 24);
    await _refreshMiniWindow();
  });
  Future<void> setPalette(String value) => _change(() async {
    if (!await _prefs.setString('desktop.palette', value)) throw Exception();
    palette = value;
  });
  Future<void> _applyMode(
    bool small,
    bool more,
    bool pinned,
    MiniLayout style,
    bool through,
  ) async {
    await _channel.invokeMethod<void>('mode', {
      'mini': small,
      'expanded': more,
      'topmost': small && pinned,
      'layout': style.name,
      'opacity': opacity,
      'radius': radius,
      'passThrough': small && through,
      for (final entry in options.entries)
        entry.key.name:
            small && entry.value && !(entry.key == MiniOption.embed && pinned),
    });
  }

  Future<void> _mode(
    bool small,
    bool more,
    bool pinned, {
    bool through = false,
  }) => _change(() async {
    await _applyMode(small, more, pinned, layout, through);
    final restored = mini && !small;
    mini = small;
    if (restored) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_closed && !mini) onMainRestored?.call();
      });
    }
    expanded = more;
    passThrough = small && through;
    if (pinned && options[MiniOption.embed] == true) {
      options[MiniOption.embed] = false;
      await _save('embed', false);
    }
    if (pinned != topmost) await _save('topmost', topmost = pinned);
  });
  Future<void> changePassThrough(bool next) =>
      _mode(true, expanded, topmost, through: next);

  Future<void> toggleMini() async {
    if (!mini && !canSwitch()) return;
    FocusManager.instance.primaryFocus?.unfocus();
    await _mode(!mini, false, topmost);
  }

  Future<void> showMiniMenu() => _channel.invokeMethod<void>('miniMenu');

  Future<void> expand() => _mode(true, !expanded, topmost);
  Future<void> pin() => _mode(true, expanded, !topmost, through: passThrough);
  Future<void> drag() async {
    if (options[MiniOption.locked] == true) return;
    try {
      await _channel.invokeMethod<void>('drag');
    } on Exception {
      if (!_closed) message('窗口暂时无法拖动');
    }
  }

  Future<void> openCourse(Course course, int week) async {
    if (mini) await toggleMini();
    if (_closed || mini || !canSwitch()) return;
    showWeek();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_closed && canSwitch()) {
        courseRequest.value = (course: course, week: week);
      }
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  @override
  void dispose() {
    _closed = true;
    _releaseImages?.cancel();
    _trayTimer?.cancel();
    _store?.removeListener(_updateSummary);
    if (_connected) {
      WidgetsBinding.instance.removeObserver(this);
      _channel.setMethodCallHandler(null);
    }
    minute.dispose();
    syncRequest.dispose();
    electricityRequest.dispose();
    courseRequest.dispose();
    super.dispose();
  }
}
