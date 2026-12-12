import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/app_version.dart';
import '../../core/models/schedule_data.dart';
import '../../core/ui/app_ui.dart';
import '../../core/storage/settings_store.dart';
import '../../core/widgets/widget_data.dart';
import '../../data/update_service.dart';
import '../update/update_dialog.dart';

const _nativeChannel = MethodChannel('newclass/native');

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final Future<String> _versionLabel = AppVersion.label();

  @override
  Widget build(BuildContext context) {
    final store = context.watch<SettingsStore>();
    final scheme = Theme.of(context).colorScheme;
    final start = store.semesterStart;
    final schedule = store.schedule;
    const separator = Divider(indent: 58, endIndent: 14);
    return Material(
      color: scheme.surface,
      child: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
          children: [
            const PageHeader(title: '设置'),
            const SizedBox(height: 16),
            _Paper(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _SettingsRow(
                    icon: Icons.badge_outlined,
                    label: '教务账号',
                    value: store.account,
                    onTap: () => _editAccount(context, store),
                  ),
                  separator,
                  _SettingsRow(
                    icon: Icons.lock_outline_rounded,
                    label: '密码',
                    value: store.password.isEmpty ? '' : '••••••••',
                    onTap: () => _editPassword(context, store),
                  ),
                  separator,
                  _SettingsRow(
                    icon: Icons.meeting_room_outlined,
                    accent: scheme.tertiary,
                    label: '宿舍房间号',
                    value: store.roomNo,
                    onTap: () => _editRoom(context, store),
                  ),
                  separator,
                  _SettingsRow(
                    icon: Icons.calendar_today_outlined,
                    accent: scheme.secondary,
                    label: '开学日期',
                    value: start == null
                        ? ''
                        : DateFormat('yyyy.MM.dd').format(start),
                    onTap: () => _pickSemesterStart(context, store),
                  ),
                  _SemesterInfo(schedule: schedule),
                ],
              ),
            ),
            const SizedBox(height: 20),
            const SectionLabel(text: '桌面组件'),
            const SizedBox(height: 10),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: _WidgetTile(
                      schedule: true,
                      onTap: () => _pinWidget(context, schedule: true),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _WidgetTile(
                      schedule: false,
                      onTap: () => _pinWidget(context, schedule: false),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            _Paper(
              child: FutureBuilder<String>(
                future: _versionLabel,
                builder: (context, snapshot) => _SettingsRow(
                  icon: Icons.system_update_alt_rounded,
                  label: '检查更新',
                  value: snapshot.data ?? 'newclass',
                  onTap: () => _checkUpdate(context),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _editAccount(BuildContext context, SettingsStore store) async {
    final value = await _showTextEditor(
      context,
      title: '教务账号',
      initial: store.account,
      validator: (value) => value.trim().isEmpty ? '请输入教务账号' : null,
    );
    if (value == null || !context.mounted) return;
    final widgets = context.read<WidgetPublisher>();
    await store.updateAccount(value);
    await widgets.publishSchedule(
      schedule: store.schedule,
      semesterStart: store.semesterStart,
    );
  }

  Future<void> _editPassword(BuildContext context, SettingsStore store) async {
    final value = await _showTextEditor(
      context,
      title: '密码',
      initial: '',
      obscure: true,
      hint: '输入新密码',
      validator: (value) => value.isEmpty ? '请输入密码' : null,
    );
    if (value == null || !context.mounted) return;
    await store.updatePassword(value);
  }

  Future<void> _editRoom(BuildContext context, SettingsStore store) async {
    final value = await _showTextEditor(
      context,
      title: '宿舍房间号',
      initial: store.roomNo,
      hint: '2620',
      numeric: true,
      validator: (value) =>
          SettingsStore.isValidRoomNo(value) ? null : '房间号应为 3-6 位数字',
    );
    if (value == null || !context.mounted) return;
    if (value == store.roomNo) return;
    final widgets = context.read<WidgetPublisher>();
    await store.updateRoomNo(value);
    await store.clearBalance();
    await widgets.publishElectricity(null);
    await widgets.publishSchedule(
      schedule: store.schedule,
      semesterStart: store.semesterStart,
    );
  }

  Future<void> _pickSemesterStart(
    BuildContext context,
    SettingsStore store,
  ) async {
    final now = DateTime.now();
    final initial = store.semesterStart ?? SemesterCalendar.mondayOf(now);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
      helpText: '开学日期',
    );
    if (picked == null || !context.mounted) return;
    final widgets = context.read<WidgetPublisher>();
    await store.setSemesterStart(picked);
    await widgets.publishSchedule(
      schedule: store.schedule,
      semesterStart: store.semesterStart,
    );
  }

  Future<void> _pinWidget(
    BuildContext context, {
    required bool schedule,
  }) async {
    final widgets = context.read<WidgetPublisher>();
    final pinned = schedule
        ? await widgets.pinSchedule()
        : await widgets.pinElectricity();
    if (!context.mounted) return;
    if (pinned) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('已请求添加；若没有弹窗，请允许「桌面快捷方式」权限后重试'),
          action: SnackBarAction(label: '设置', onPressed: _openAppSettings),
        ),
      );
      return;
    }
    final name = schedule ? '今日课表' : '寝室电费';
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => _SettingsSheet(
        title: '未能添加$name',
        icon: Icons.widgets_outlined,
        action: '打开应用设置',
        dismiss: '知道了',
        onPressed: () {
          Navigator.of(sheetContext).pop();
          _openAppSettings();
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SectionLabel(text: '手动添加'),
            const SizedBox(height: 4),
            Text('长按桌面空白处 → 添加小部件 → newclass → $name'),
            const SizedBox(height: 16),
            Text(
              '小米 / Redmi 权限设置',
              style: Theme.of(sheetContext).textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            const Text('在应用信息中打开「权限管理」→「特殊权限」，允许「桌面快捷方式」后重试。'),
          ],
        ),
      ),
    );
  }

  Future<void> _openAppSettings() async {
    try {
      await _nativeChannel.invokeMethod('openAppSettings');
    } catch (_) {}
  }

  Future<void> _checkUpdate(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final service = UpdateService();
    try {
      final info = await service.check();
      if (!context.mounted) return;
      if (info == null) {
        messenger.showSnackBar(const SnackBar(content: Text('已是最新版本')));
      } else {
        await showUpdateDialog(context, info);
      }
    } on UpdateException catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(error.message)));
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text('检查更新失败')));
    } finally {
      service.close();
    }
  }

  Future<String?> _showTextEditor(
    BuildContext context, {
    required String title,
    required String initial,
    String? hint,
    bool obscure = false,
    bool numeric = false,
    required String? Function(String value) validator,
  }) {
    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _TextEditSheet(
        title: title,
        initial: initial,
        hint: hint,
        obscure: obscure,
        numeric: numeric,
        validator: validator,
      ),
    );
  }
}

class _Paper extends StatelessWidget {
  const _Paper({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerLowest,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: child,
    );
  }
}

class _SettingsRow extends StatelessWidget {
  const _SettingsRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.onTap,
    this.accent,
  });

  final IconData icon;
  final String label;
  final String value;
  final VoidCallback onTap;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = accent ?? scheme.primary;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
        child: Row(
          children: [
            IconBadge(
              icon: icon,
              size: 32,
              radius: 10,
              iconSize: 18,
              color: color,
              background: color.withValues(alpha: 0.1),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 10,
                runSpacing: 2,
                children: [
                  Text(label, style: theme.textTheme.titleSmall),
                  Text(
                    value.isEmpty ? '未设置' : value,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Icon(Icons.chevron_right_rounded, size: 19, color: scheme.outline),
          ],
        ),
      ),
    );
  }
}

class _SemesterInfo extends StatelessWidget {
  const _SemesterInfo({required this.schedule});

  final ScheduleData? schedule;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final data = schedule;
    return ColoredBox(
      color: scheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: DefaultTextStyle(
          style: theme.textTheme.bodySmall!.copyWith(
            color: scheme.onSurfaceVariant,
          ),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 10,
            runSpacing: 4,
            children: [
              if (data != null && data.semester.isNotEmpty)
                Text('学期 ${data.semester}'),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.sync_rounded,
                    size: 15,
                    color: data == null ? scheme.outline : scheme.secondary,
                  ),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      data == null
                          ? '课表未同步'
                          : '同步于 ${DateFormat('M-d HH:mm').format(data.fetchedAt)}',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WidgetTile extends StatelessWidget {
  const _WidgetTile({required this.schedule, required this.onTap});

  final bool schedule;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = schedule ? scheme.primary : scheme.secondary;
    final name = schedule ? '今日课表' : '寝室电费';
    return Semantics(
      label: '添加$name组件',
      button: true,
      onTap: onTap,
      excludeSemantics: true,
      child: _Paper(
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Ink(
                  height: 80,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: FittedBox(
                    child: CustomPaint(
                      size: const Size(124, 80),
                      painter: _WidgetPreview(scheme, schedule),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 4,
                    runSpacing: 6,
                    children: [
                      Text(name, style: theme.textTheme.titleSmall),
                      IconBadge(
                        icon: Icons.add_rounded,
                        color: color,
                        background: color.withValues(alpha: 0.12),
                        size: 28,
                        radius: 14,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// A fixed drawing space keeps both previews aligned as their tiles resize.
class _WidgetPreview extends CustomPainter {
  const _WidgetPreview(this.scheme, this.schedule);

  final ColorScheme scheme;
  final bool schedule;

  @override
  void paint(Canvas canvas, Size size) {
    final accent = schedule ? scheme.primary : scheme.secondary;
    final paper = scheme.surfaceContainerLowest;
    final pen = Paint()..strokeCap = StrokeCap.round;
    void block(
      double x,
      double y,
      double w,
      double h,
      double radius,
      Color color,
    ) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, y, w, h),
          Radius.circular(radius),
        ),
        pen..color = color,
      );
    }

    block(12, 14, 100, 56, 11, accent.withValues(alpha: 0.15));
    block(12, 11, 100, 56, 11, paper);
    if (schedule) {
      // Bound calendar page and two course markers.
      block(21, 23, 32, 34, 6, accent.withValues(alpha: 0.12));
      block(21, 23, 32, 9, 4, accent);
      block(21, 28, 32, 4, 0, accent);
      for (final x in [27.0, 44.0]) {
        block(x, 19, 3, 8, 1.5, scheme.onSurface);
      }
      for (var i = 0; i < 6; i++) {
        canvas.drawCircle(
          Offset(28.0 + i % 3 * 9, i < 3 ? 40 : 49),
          i == 4 ? 3.5 : 2,
          pen
            ..color = i == 4 ? scheme.tertiary : accent.withValues(alpha: 0.55),
        );
      }
      for (final y in [24.0, 43.0]) {
        block(62, y, 3, 13, 1.5, y == 24 ? accent : scheme.tertiary);
        block(
          69,
          y,
          y == 24 ? 32 : 26,
          4,
          2,
          scheme.onSurface.withValues(alpha: 0.6),
        );
        block(69, y + 9, y == 24 ? 21 : 29, 3, 1.5, scheme.outlineVariant);
      }
    } else {
      // Lightning cutout instead of an invented charge reading.
      block(20, 25, 38, 25, 6, accent);
      block(22, 27, 34, 21, 4, paper);
      block(60, 33, 3, 9, 1.5, accent);
      block(25, 30, 28, 15, 2, accent.withValues(alpha: 0.15));
      final bolt = Path()
        ..moveTo(42, 29)
        ..lineTo(32, 39)
        ..lineTo(38, 39)
        ..lineTo(36, 46)
        ..lineTo(46, 35)
        ..lineTo(40, 35)
        ..close();
      canvas.drawPath(bolt, pen..color = accent);
      block(71, 25, 20, 4, 2, scheme.outline);
      block(71, 35, 31, 7, 3.5, accent);
      block(71, 48, 24, 3, 1.5, scheme.outlineVariant);
      pen
        ..color = scheme.tertiary
        ..strokeWidth = 2;
      canvas.drawLine(const Offset(95, 22), const Offset(96, 18), pen);
      canvas.drawLine(const Offset(100, 25), const Offset(104, 22), pen);
    }
  }

  @override
  bool shouldRepaint(_WidgetPreview oldDelegate) =>
      oldDelegate.scheme != scheme || oldDelegate.schedule != schedule;
}

class _SettingsSheet extends StatelessWidget {
  const _SettingsSheet({
    required this.title,
    required this.icon,
    required this.child,
    required this.onPressed,
    this.action = '保存',
    this.dismiss = '取消',
  });

  final String title;
  final IconData icon;
  final Widget child;
  final VoidCallback? onPressed;
  final String action;
  final String dismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  IconBadge(icon: icon, size: 36, radius: 11),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(title, style: theme.textTheme.titleLarge),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              child,
              const SizedBox(height: 20),
              OverflowBar(
                alignment: MainAxisAlignment.end,
                spacing: 12,
                overflowSpacing: 6,
                overflowAlignment: OverflowBarAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(dismiss),
                  ),
                  PrimaryButton(label: action, onPressed: onPressed),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TextEditSheet extends StatefulWidget {
  const _TextEditSheet({
    required this.title,
    required this.initial,
    required this.obscure,
    required this.numeric,
    required this.validator,
    this.hint,
  });

  final String title;
  final String initial;
  final String? hint;
  final bool obscure;
  final bool numeric;
  final String? Function(String value) validator;

  @override
  State<_TextEditSheet> createState() => _TextEditSheetState();
}

class _TextEditSheetState extends State<_TextEditSheet> {
  late final TextEditingController _controller;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initial);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool get _valid => widget.validator(_controller.text) == null;

  void _submit() {
    final error = widget.validator(_controller.text);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.of(context).pop(_controller.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    return _SettingsSheet(
      title: widget.title,
      icon: widget.obscure
          ? Icons.lock_outline_rounded
          : widget.numeric
          ? Icons.meeting_room_outlined
          : Icons.badge_outlined,
      onPressed: _valid ? _submit : null,
      child: TextField(
        controller: _controller,
        autofocus: true,
        obscureText: widget.obscure,
        keyboardType: widget.numeric ? TextInputType.number : null,
        inputFormatters: widget.numeric
            ? [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(6),
              ]
            : null,
        decoration: InputDecoration(
          hintText: widget.hint,
          errorText: _error,
          errorMaxLines: 3,
        ),
        onChanged: (value) => setState(() {
          if (_error != null) _error = widget.validator(value);
        }),
        onSubmitted: (_) => _submit(),
      ),
    );
  }
}
