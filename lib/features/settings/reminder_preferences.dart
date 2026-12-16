import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/reminders.dart';
import '../../data/pickup_watch.dart';

class ReminderPreferences extends StatefulWidget {
  const ReminderPreferences({super.key});

  @override
  State<ReminderPreferences> createState() => _ReminderPreferencesState();
}

class _ReminderPreferencesState extends State<ReminderPreferences>
    with WidgetsBindingObserver {
  Map<String, dynamic> _values = {};
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_busy) _load();
  }

  Future<void> _load() async {
    final values = await Reminders.state();
    if (mounted && !_busy) {
      setState(() {
        _values = values;
        _error = null;
      });
    }
  }

  Future<void> _change(String key, Object value) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (value == true && !await Reminders.requestPermission()) {
        _values = await Reminders.state();
        _error = '未获得通知权限，其他功能仍可使用';
        return;
      }
      final updated = await Reminders.configure({key: value});
      if (updated.isEmpty) {
        _error = '保存失败，请稍后重试';
        return;
      }
      _values = updated;
      if (key == 'pickup' && value == false) await PickupWatch.cancelAll();
    } catch (_) {
      _error = '设置未完成，请重试';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editValues(bool course) async {
    var text = course
        ? '${_values['minutes']}'
        : (_values['thresholds'] as List).join('、');
    String? error;
    final result = await showDialog<Object>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          scrollable: true,
          title: Text(course ? '提前提醒' : '低电量提醒档位'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (course)
                Wrap(
                  spacing: 6,
                  children: [
                    for (final n in [5, 10, 15, 30])
                      ActionChip(
                        label: Text('$n 分钟'),
                        onPressed: () => Navigator.pop(context, n),
                      ),
                  ],
                ),
              const SizedBox(height: 12),
              TextFormField(
                initialValue: text,
                keyboardType: course
                    ? TextInputType.number
                    : TextInputType.text,
                decoration: InputDecoration(
                  labelText: course ? '自定义分钟数' : '低于以下度数时提醒',
                  helperText: course ? '1 至 1440 分钟' : '用空格或逗号分隔，最多 5 档',
                  errorText: error,
                ),
                onChanged: (value) => text = value,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                final parsed = text
                    .trim()
                    .split(RegExp(r'[\s、,，]+'))
                    .map((s) => int.tryParse(s) ?? 0)
                    .toList();
                if (parsed.length > (course ? 1 : 5) ||
                    parsed.any((n) => n < 1 || n > (course ? 1440 : 9999))) {
                  update(
                    () =>
                        error = course ? '请输入有效分钟数' : '请输入 1 至 9999 的整数，最多 5 档',
                  );
                  return;
                }
                Navigator.pop<Object>(
                  context,
                  course ? parsed.single : parsed.toSet().toList(),
                );
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    if (mounted && result != null) {
      await _change(course ? 'minutes' : 'thresholds', result);
    }
  }

  Widget _toggle(String key, String label, String detail) => SwitchListTile(
    key: ValueKey('reminder-$key'),
    title: Text(label),
    subtitle: Text(detail),
    value: _values[key] == true,
    onChanged: _busy ? null : (enabled) => _change(key, enabled),
  );

  String _clock(TimeOfDay time) =>
      '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';

  String _briefingStatus() {
    final pending = _values['briefingPending'] == true;
    final next = _values['briefingNextAt'];
    final now = DateTime.now();
    final lines = <String>[if (pending) '有简报待补发'];
    if (_values['canNotify'] != true) {
      lines.add('简报已暂停，请检查系统通知设置');
    } else if (_values['briefingArmed'] == false || next == 0) {
      lines.add('简报排程失败，请检查系统设置后重新开启简报');
    } else if (_values['briefingArmed'] == true &&
        next is int &&
        next > now.millisecondsSinceEpoch) {
      final at = DateTime.fromMillisecondsSinceEpoch(next);
      final tomorrow = DateTime(now.year, now.month, now.day + 1);
      final day = DateUtils.isSameDay(at, now)
          ? '今天'
          : DateUtils.isSameDay(at, tomorrow)
          ? '明天'
          : '${at.month}月${at.day}日';
      lines.add('下次提醒：$day ${_clock(TimeOfDay.fromDateTime(at))}');
    } else if (!pending) {
      lines.add('暂时无法获取下次简报时间');
    }
    return lines.join('\n');
  }

  Future<void> _testBriefing() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final granted = await Reminders.requestPermission();
      final current = await Reminders.state();
      if (!mounted) return;
      if (current.isNotEmpty) _values = current;
      String? failure;
      if (!granted || current['permission'] == false) {
        failure = '未获得通知权限，请在系统设置中允许通知';
      } else if (current['channelSilent'] == false) {
        failure = '请将提醒渠道设为静音，关闭声音和振动后再试';
      } else if (current['canNotify'] != true ||
          current['enabled'] == false ||
          current['channelEnabled'] == false) {
        failure = '无法试发，请检查系统通知和静音提醒渠道是否开启';
      } else if (!await Reminders.testBriefing()) {
        failure = '简报试发失败，请检查系统通知设置后重试';
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(failure ?? '已静音试发简报，请查看通知栏'),
            action: failure == null
                ? null
                : SnackBarAction(label: '系统通知设置', onPressed: _systemSettings),
          ),
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _briefing({required bool morning}) {
    final slot = morning ? 'morning' : 'evening';
    final label = morning ? '早间简报' : '晚间简报';
    final minute = _values['${slot}Minute'] as int? ?? (morning ? 420 : 1260);
    final time = TimeOfDay(hour: minute ~/ 60, minute: minute % 60);
    final off = _values['${slot}Briefing'] != true;
    return Column(
      children: [
        _toggle(
          '${slot}Briefing',
          label,
          morning ? '今日课程、天气与待办，每天一次' : '明日课程、天气与待办，每天一次',
        ),
        ListTile(
          key: ValueKey('reminder-${slot}Minute'),
          title: Text('$label时间'),
          subtitle: off && defaultTargetPlatform == TargetPlatform.android
              ? Text('$label未开启，修改时间不会开启提醒')
              : null,
          trailing: Text('${_clock(time)} ›'),
          enabled: !_busy,
          onTap: () async {
            final picked = await showTimePicker(
              context: context,
              initialTime: time,
              helpText: '$label时间',
            );
            if (mounted && picked != null && picked != time) {
              await _change('${slot}Minute', picked.hour * 60 + picked.minute);
            }
          },
        ),
      ],
    );
  }

  Future<void> _systemSettings() async {
    const channel = MethodChannel('newclass/native');
    try {
      if (_values['permission'] != true ||
          _values['enabled'] != true ||
          await channel.invokeMethod<bool>('notificationSettings') != true) {
        await channel.invokeMethod<void>('openAppSettings');
      }
    } catch (_) {
      if (mounted) setState(() => _error = '请在系统设置中查看 newclass 通知权限');
    }
  }

  @override
  Widget build(BuildContext context) {
    final ios = defaultTargetPlatform == TargetPlatform.iOS;
    if (kIsWeb || (!ios && defaultTargetPlatform != TargetPlatform.android)) {
      return const SizedBox.shrink();
    }
    final colors = Theme.of(context).colorScheme;
    final minutes = _values['minutes'] ?? 10;
    final levels = (_values['thresholds'] as List? ?? [30, 15, 8]).join(' / ');
    final briefingEnabled =
        _values['morningBriefing'] == true ||
        _values['eveningBriefing'] == true;
    final active =
        briefingEnabled ||
        [
          'course',
          'live',
          'changes',
          'taskReminders',
          'power',
          'pickup',
        ].any((key) => _values[key] == true);
    final warning =
        _error ??
        (active &&
                (_values['enabled'] == false ||
                    _values['channelEnabled'] == false)
            ? '系统通知已关闭，提醒已暂停'
            : _values['channelSilent'] == false
            ? '提醒已暂停。请在系统通知设置中将声音设为「无」、关闭振动，再选择「静音」。'
            : active && _values['canNotify'] != true
            ? '提醒已暂停，请检查系统通知权限'
            : null);
    return Material(
      color: colors.secondaryContainer,
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        key: const PageStorageKey('reminders'),
        shape: const Border(),
        collapsedShape: const Border(),
        leading: Icon(
          Icons.notifications_paused_outlined,
          color: colors.secondary,
        ),
        textColor: colors.onSecondaryContainer,
        title: const Text('静音提醒'),
        subtitle: Text(warning ?? '仅在通知栏显示，不响铃、不振动'),
        onExpansionChanged: (open) {
          if (open) _load();
        },
        children: [
          if (_values.isEmpty)
            const ListTile(title: Text('暂时无法读取通知设置'))
          else ...[
            _toggle('course', '上课提醒', '提前 $minutes 分钟，同门连堂只提醒一次'),
            if (_values['course'] == true)
              ListTile(
                title: const Text('提前时间'),
                trailing: Text('$minutes 分钟 ›'),
                onTap: () => _editValues(true),
              ),
            if (ios)
              const ListTile(
                subtitle: Text(
                  '仅静音显示。iOS 会预排最近 60 条提醒，打开应用或后台刷新时补充。简报使用排程时的本机缓存。',
                ),
              ),
            if (!ios)
              _toggle(
                'live',
                '实时课程通知',
                _values['promoted'] == true
                    ? '课前 10 分钟倒计时，课中显示进度和下节课教室，支持 Android 16 实时更新'
                    : '课前 10 分钟倒计时，课中显示进度和下节课教室。支持时使用 Android 16 实时更新',
              ),
            _toggle('changes', '课表变动提醒', '同步发现课表变动时静音通知'),
            _briefing(morning: true),
            _briefing(morning: false),
            if (!ios) ...[
              if (briefingEnabled) ListTile(title: Text(_briefingStatus())),
              ListTile(
                key: const ValueKey('reminder-testBriefing'),
                title: const Text('试发静音简报'),
                subtitle: const Text('仅试发一次，不影响正式简报'),
                trailing: const Icon(Icons.send_outlined),
                enabled: !_busy,
                onTap: _testBriefing,
              ),
            ],
            if (!ios &&
                _values['exact'] == false &&
                (_values['course'] == true ||
                    _values['live'] == true ||
                    briefingEnabled ||
                    _values['taskReminders'] == true))
              const ListTile(subtitle: Text('未允许精确闹钟，课程、待办和简报可能延迟或跳过')),
            _toggle('power', '低电量提醒', '低于 $levels 度时提醒，学校读数可能延迟'),
            if (_values['power'] == true) ...[
              ListTile(
                title: const Text('自定义提醒档位'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _editValues(false),
              ),
              _toggle('forecast', '用电估算提醒', '有足够记录时提示预计低电量或异常用量'),
            ],
            _toggle(
              'pickup',
              '外卖入柜提醒',
              ios ? '需在外卖查询页单独开启，后台检查由 iOS 安排，可能跳过' : '需在外卖查询页为订单开启限时检查',
            ),
            ListTile(
              title: const Text('系统通知设置'),
              trailing: const Icon(Icons.open_in_new),
              onTap: _systemSettings,
            ),
          ],
        ],
      ),
    );
  }
}
