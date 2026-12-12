import 'package:flutter/services.dart';
import 'package:intl/intl.dart' show DateFormat;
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
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final start = store.semesterStart;
    const separator = Divider(indent: 58, endIndent: 14);
    return Material(
      color: scheme.surface,
      child: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          children: [
            _Paper(
              color: scheme.surfaceContainerLowest,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const PageHeader(title: '设置'),
                          const SizedBox(height: 2),
                          Text(
                            '学期首日所在周为课表第 1 周',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    const IconBadge(
                      icon: Icons.tune_rounded,
                      size: 46,
                      radius: 16,
                      iconSize: 23,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            _SettingsPanel(
              title: '教务登录',
              color: dark ? scheme.surfaceContainer : const Color(0xFFF5F3EE),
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
              ],
            ),
            const SizedBox(height: 10),
            _SettingsPanel(
              title: '住宿与学期',
              color: dark
                  ? scheme.surfaceContainerHigh
                  : const Color(0xFFFFEEC3),
              children: [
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
                _SemesterInfo(schedule: store.schedule),
              ],
            ),
            const SizedBox(height: 14),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 4),
              child: SectionLabel(text: '桌面组件'),
            ),
            const SizedBox(height: 8),
            _WidgetPreviews(
              onScheduleTap: () => _pinWidget(context, schedule: true),
              onElectricityTap: () => _pinWidget(context, schedule: false),
            ),
            const SizedBox(height: 10),
            _SettingsPanel(
              title: '应用版本',
              color: scheme.surfaceContainerLowest,
              children: [
                FutureBuilder<String>(
                  future: _versionLabel,
                  builder: (context, snapshot) => _SettingsRow(
                    icon: Icons.system_update_alt_rounded,
                    label: '检查更新',
                    value: snapshot.data ?? 'newclass',
                    onTap: () => _checkUpdate(context),
                  ),
                ),
              ],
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
  const _Paper({required this.color, required this.child});

  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: color,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: scheme.onSurface.withValues(alpha: 0.10)),
      ),
      child: child,
    );
  }
}

class _SettingsPanel extends StatelessWidget {
  const _SettingsPanel({
    required this.title,
    required this.color,
    required this.children,
  });

  final String title;
  final Color color;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return _Paper(
      color: color,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 9, 14, 1),
            child: SectionLabel(text: title),
          ),
          ...children,
        ],
      ),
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
    return Container(
      margin: const EdgeInsets.fromLTRB(10, 0, 10, 10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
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

class _WidgetPreviews extends StatelessWidget {
  const _WidgetPreviews({
    required this.onScheduleTap,
    required this.onElectricityTap,
  });

  final VoidCallback onScheduleTap;
  final VoidCallback onElectricityTap;

  @override
  Widget build(BuildContext context) {
    final schedule = _WidgetTile(schedule: true, onTap: onScheduleTap);
    final electricity = _WidgetTile(schedule: false, onTap: onElectricityTap);
    return LayoutBuilder(
      builder: (context, constraints) {
        final titleSize =
            Theme.of(context).textTheme.titleSmall?.fontSize ?? 14;
        final labelSize = MediaQuery.textScalerOf(context).scale(titleSize);
        // Reserve room for the four-character title, padding, and add button.
        final minTileWidth = 60 + 4 * labelSize;
        if (constraints.maxWidth < 2 * minTileWidth + 10) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [schedule, const SizedBox(height: 10), electricity],
          );
        }
        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: schedule),
              const SizedBox(width: 10),
              Expanded(child: electricity),
            ],
          ),
        );
      },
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
    final color = scheme.primary;
    final background = scheme.surfaceContainerLow;
    final name = schedule ? '今日课表' : '寝室电费';
    return Semantics(
      label: '添加$name组件',
      button: true,
      onTap: onTap,
      excludeSemantics: true,
      child: _Paper(
        color: background,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: 78,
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
    final dark = scheme.brightness == Brightness.dark;
    Color pair(int day, int night) => Color(dark ? night : day);
    final paper = pair(0xFFFFFCF3, 0xFF31291F);
    final ink = pair(0xFF412C20, 0xFFFFF3DF);
    final sub = pair(0xFF745C47, 0xFFD0BCA6);
    final accent = pair(0xFF994617, 0xFFFFB559);
    final bounds = Offset.zero & size;
    final gradient = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: schedule
          ? [pair(0xFFFFE1A2, 0xFF543D25), pair(0xFFFFF6DC, 0xFF34291F)]
          : [paper, pair(0xFFFFF2D1, 0xFF382D1E)],
    );
    canvas.save();
    canvas.clipRRect(
      RRect.fromRectAndRadius(bounds, const Radius.circular(12)),
    );
    canvas.drawRect(bounds, Paint()..shader = gradient.createShader(bounds));
    final wave = schedule
        ? (Path()
            ..moveTo(0, 24)
            ..cubicTo(32, 19, 69, 34, 124, 20))
        : (Path()
            ..moveTo(0, 55)
            ..cubicTo(33, 43, 53, 59, 85, 51)
            ..quadraticBezierTo(108, 44, 124, 49));
    canvas.drawPath(
      wave
        ..lineTo(124, 80)
        ..lineTo(0, 80)
        ..close(),
      Paint()..color = schedule ? paper : pair(0xFFFFE3AB, 0xFF503923),
    );

    void label(
      String value,
      double x,
      double y,
      double fontSize,
      Color color, {
      bool bold = false,
    }) {
      final text = TextPainter(
        text: TextSpan(
          text: value,
          style: TextStyle(
            color: color,
            fontSize: fontSize,
            height: 1,
            fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      text.paint(canvas, Offset(x, y - text.height / 2));
      text.dispose();
    }

    if (schedule) {
      label('今日课表', 9, 8, 9, ink, bold: true);
      label('5月18日 周一', 9, 18, 6.5, sub);
      label('余3节', 54, 18, 6.5, accent, bold: true);
      _cat(canvas, const Offset(97, 2), 1);
      final bar = Paint()
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round;
      for (final (y, start, end, course, room, color) in const [
        (34.0, '08:00', '09:35', '高等数学', '明理楼 A302', 0xFFF7A44E),
        (51.0, '10:05', '11:40', '大学英语', '文科楼 B205', 0xFF77AC87),
        (68.0, '14:00', '15:35', '计算机网络', '实验楼 C408', 0xFFE88A7F),
      ]) {
        label(start, 9, y - 3, 7, ink, bold: true);
        label(end, 9, y + 4, 6, sub);
        canvas.drawLine(
          Offset(33, y - 5),
          Offset(33, y + 5),
          bar..color = Color(color),
        );
        label(course, 39, y, 7.5, ink, bold: true);
        label(room, 82, y, 6, sub);
      }
    } else {
      _bolt(canvas, const Offset(13, 10));
      label('宿舍电量', 21, 10, 9, ink, bold: true);
      canvas.drawCircle(
        const Offset(109, 11),
        7,
        Paint()..color = pair(0xFFFCECCF, 0xFF53422F),
      );
      label('↻', 104.5, 11, 11, accent, bold: true);
      label('188.78', 8, 30, 21, ink, bold: true);
      label('度', 78, 33, 9, accent, bold: true);
      label('07:42 更新', 10, 45, 6.5, sub);
      label('杏园 3 栋', 10, 61, 8, ink, bold: true);
      label('2 层 · 206 室', 10, 71, 6.5, sub);
      _cat(canvas, const Offset(96, 41), 1.65);
    }
    canvas.restore();
  }

  void _bolt(Canvas canvas, Offset center) {
    final bolt =
        (Path()
              ..moveTo(2, -5)
              ..lineTo(-4, 1)
              ..lineTo(-1, 1)
              ..lineTo(-2, 5)
              ..lineTo(4, -1)
              ..lineTo(1, -1)
              ..close())
            .shift(center);
    canvas.drawPath(
      bolt,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = 1.4
        ..color = const Color(0xFFFFF9E5),
    );
    canvas.drawPath(bolt, Paint()..color = const Color(0xFFFFAC14));
  }

  // Both cats share a face and paws. The origin is between the ears.
  void _cat(Canvas canvas, Offset origin, double scale) {
    canvas.save();
    canvas.translate(origin.dx, origin.dy);
    canvas.scale(scale);
    final fur = Paint()..color = const Color(0xFFFFA548);
    final cream = Paint()..color = const Color(0xFFFFF0CE);
    final brown = Paint()..color = const Color(0xFF593221);
    final sparkle = Path()
      ..moveTo(0, -3)
      ..quadraticBezierTo(.5, -.5, 2.5, 0)
      ..quadraticBezierTo(.5, .5, 0, 3)
      ..quadraticBezierTo(-.5, .5, -2.5, 0)
      ..quadraticBezierTo(-.5, -.5, 0, -3);
    canvas.drawPath(sparkle.shift(const Offset(-15, 6)), fur);
    canvas.drawPath(sparkle.shift(const Offset(13, 12)), cream);
    if (!schedule) {
      canvas.drawOval(const Rect.fromLTRB(-9, 11, 9, 30), fur);
      canvas.drawOval(const Rect.fromLTRB(-6, 14, 6, 29), cream);
    }
    canvas.drawPath(
      Path()
        ..moveTo(-10, 7)
        ..lineTo(-9, 1)
        ..quadraticBezierTo(-9, -1, -5, 3)
        ..quadraticBezierTo(0, 1, 5, 3)
        ..quadraticBezierTo(9, -1, 9, 1)
        ..lineTo(10, 7)
        ..cubicTo(15, 19, -15, 19, -10, 7)
        ..close(),
      fur,
    );
    canvas.drawOval(const Rect.fromLTRB(-4, 9, 4, 14), cream);
    for (final x in [-4.0, 4.0]) {
      canvas.drawCircle(Offset(x, 8.5), 1.1, brown);
    }
    canvas.drawCircle(const Offset(0, 10.5), .9, brown);
    if (schedule) {
      final book = Paint()..color = const Color(0xFF68875D);
      for (final side in [-1.0, 1.0]) {
        canvas.drawPath(
          Path()
            ..moveTo(0, 17)
            ..quadraticBezierTo(side * 4, 14, side * 10, 15)
            ..lineTo(side * 9, 21)
            ..lineTo(0, 23)
            ..close(),
          book,
        );
      }
      canvas.drawLine(
        const Offset(0, 17),
        const Offset(0, 23),
        cream..strokeWidth = .8,
      );
    } else {
      _bolt(canvas, const Offset(0, 18));
    }
    for (final side in [-1.0, 1.0]) {
      canvas.drawCircle(Offset(side * (schedule ? 7 : 4.5), 17), 2, cream);
    }
    canvas.restore();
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
