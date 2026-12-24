import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/storage/settings_store.dart';
import '../../core/ui/app_ui.dart';
import '../../desktop/desktop_controller.dart';
import '../calendar/campus_calendar.dart';
import '../academic/academic_page.dart';
import '../classrooms/classrooms.dart';
import '../friends/friends.dart';
import '../report/semester_report.dart';
import '../schedule/insights.dart';
import '../schedule/schedule_preferences.dart';
import '../search/global_search.dart';
import '../tasks/task_store.dart';
import '../tasks/tasks.dart';

class StudyScreen extends StatefulWidget {
  const StudyScreen({super.key, this.now = DateTime.now});

  final DateTime Function() now;

  @override
  State<StudyScreen> createState() => _StudyScreenState();
}

class _StudyScreenState extends State<StudyScreen> {
  Timer? _tick;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tick?.cancel();
    if (ModalRoute.isCurrentOf(context) == true) {
      _tick = Timer.periodic(
        const Duration(minutes: 1),
        (_) => setState(() {}),
      );
      final tasks = TaskStore.of(context.watch<SettingsStore>());
      if (!tasks.ready) unawaited(tasks.ensureLoaded());
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final desktop = DesktopController.maybeOf(context) != null;
    final settings = context.watch<SettingsStore>();
    final tasks = TaskStore.of(settings);
    final colors = Theme.of(context).colorScheme;
    final now = widget.now();
    final stats = settings.schedule == null
        ? null
        : courseStatistics(settings, now);
    return SafeArea(
      child: LayoutBuilder(
        builder: (context, bounds) {
          final spacious = desktop && bounds.maxWidth > 850;
          final summaries = [
            ListenableBuilder(
              listenable: tasks,
              builder: (context, _) {
                final pending = tasks.items.where((item) => !item.done);
                final due = pending.where(
                  (item) => DateUtils.isSameDay(item.due, now),
                );
                return _Summary(
                  title: '作业与待办',
                  desktop: spacious,
                  progress:
                      spacious &&
                          tasks.ready &&
                          !tasks.failed &&
                          tasks.items.isNotEmpty
                      ? (tasks.items.length - pending.length) /
                            tasks.items.length
                      : null,
                  progressLabel: '已完成',
                  icon: Icons.checklist_rounded,
                  color: colors.primary,
                  value: !tasks.ready
                      ? '读取中…'
                      : tasks.failed
                      ? '读取失败'
                      : '${pending.length} 项待完成',
                  detail: tasks.ready && !tasks.failed
                      ? '今日到期 ${due.length} 项'
                      : '查看待办',
                  page: const TasksPage(),
                );
              },
            ),
            _Summary(
              title: '课程统计',
              desktop: spacious,
              progress: stats?.progress,
              progressLabel: '学期进度',
              icon: Icons.bar_chart_rounded,
              color: colors.secondary,
              value: stats == null
                  ? '暂无课表'
                  : '本周剩 ${stats.thisWeek.remaining} 次',
              detail: stats == null
                  ? '同步或添加后查看'
                  : spacious
                  ? '本周共 ${stats.thisWeek.sessions} 次课'
                  : '学期进度 ${(stats.progress * 100).floor()}%',
              page: const StatisticsPage(),
            ),
          ];
          final scaler = MediaQuery.textScalerOf(context);
          final available = bounds.maxWidth - 40;
          final narrow =
              !spacious && available < 12 + 2 * (72 + scaler.scale(15) * 5);
          final wide =
              spacious || available >= 16 + 2 * (102 + scaler.scale(16) * 9);
          return ListView(
            key: const PageStorageKey('study'),
            padding: spacious
                ? const EdgeInsets.fromLTRB(24, 24, 24, 32)
                : EdgeInsets.fromLTRB(
                    20,
                    16,
                    20,
                    24 + MediaQuery.paddingOf(context).bottom,
                  ),
            children: [
              PageHeader(
                title: '学习',
                actions: [
                  if (spacious)
                    FilledButton.tonalIcon(
                      onPressed: () => showGlobalSearch(context),
                      icon: const Icon(Icons.search_rounded, size: 19),
                      label: const Text('全局搜索'),
                    )
                  else
                    IconButton.filled(
                      style: IconButton.styleFrom(
                        backgroundColor: colors.surfaceContainerLowest,
                        foregroundColor: colors.onSurface,
                      ),
                      tooltip: '全局搜索',
                      onPressed: () => showGlobalSearch(context),
                      icon: const Icon(Icons.search_rounded),
                    ),
                ],
              ),
              SizedBox(height: spacious ? 22 : 16),
              if (narrow)
                Column(
                  spacing: 10,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: summaries,
                )
              else
                IntrinsicHeight(
                  child: Row(
                    spacing: spacious ? 20 : 12,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final card in summaries) Expanded(child: card),
                    ],
                  ),
                ),
              if (spacious && stats != null && stats.byWeek.isNotEmpty) ...[
                const SizedBox(height: 18),
                _WeekLoad(
                  values: [for (final week in stats.byWeek) week.sessions],
                  current: stats.currentWeek,
                ),
              ],
              const SizedBox(height: 24),
              Flex(
                direction: wide ? Axis.horizontal : Axis.vertical,
                crossAxisAlignment: wide
                    ? CrossAxisAlignment.start
                    : CrossAxisAlignment.stretch,
                spacing: spacious
                    ? 20
                    : wide
                    ? 16
                    : 24,
                children: [
                  for (final group in [
                    _Group('日程与自习', [
                      (
                        '考试安排',
                        Icons.assignment_outlined,
                        const AcademicPage(),
                        '查看考试时间、考场和座位号',
                      ),
                      (
                        '校历与倒计时',
                        Icons.event_available_outlined,
                        const CalendarPage(),
                        '查看学期安排，添加重要日期',
                      ),
                      (
                        '空教室查询',
                        Icons.meeting_room_outlined,
                        const ClassroomsPage(),
                        '按教学楼、节次和座位数筛选',
                      ),
                      if (!desktop)
                        (
                          '好友课表',
                          Icons.people_outline_rounded,
                          const FriendsPage(),
                          null,
                        ),
                    ], desktop: spacious),
                    _Group('课表与学期', [
                      (
                        '学期课表查询',
                        Icons.date_range_rounded,
                        const AcademicPage(exams: false),
                        '选择学年、上下学期和周次',
                      ),
                      (
                        '课表变动',
                        Icons.swap_horiz_rounded,
                        const ChangesPage(),
                        '查看课程调整和变动记录',
                      ),
                      if (!desktop)
                        (
                          '学期回顾',
                          Icons.auto_stories_outlined,
                          const SemesterReportPage(),
                          null,
                        ),
                      (
                        '课表偏好与学期存档',
                        Icons.tune_rounded,
                        const SchedulePreferencesPage(),
                        '调整节次时间，查看历史课表',
                      ),
                    ], desktop: spacious),
                  ])
                    if (wide) Expanded(child: group) else group,
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

void _open(BuildContext context, Widget page) => Navigator.push<void>(
  context,
  MaterialPageRoute<void>(builder: (_) => page),
);

class _WeekLoad extends StatelessWidget {
  const _WeekLoad({required this.values, required this.current});
  final List<int> values;
  final int? current;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), colors = theme.colorScheme;
    final peak = values.fold(1, (peak, n) => n > peak ? n : peak);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 18, 22, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('每周课次', style: theme.textTheme.titleMedium),
                ),
                if (current != null)
                  Text(
                    '第 $current 周',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: colors.primary,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, bounds) => SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                primary: false,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (final (index, n) in values.indexed)
                      Tooltip(
                        message: '第 ${index + 1} 周 · $n 次课',
                        child: SizedBox(
                          width: (bounds.maxWidth / values.length).clamp(
                            28.0,
                            bounds.maxWidth,
                          ),
                          child: Column(
                            children: [
                              Container(
                                width: 18,
                                height: 3 + 62 * n / peak,
                                decoration: BoxDecoration(
                                  color: current == index + 1
                                      ? colors.primary
                                      : colors.primary.withValues(
                                          alpha: n == 0 ? .09 : .26,
                                        ),
                                  borderRadius: BorderRadius.circular(5),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                '${index + 1}',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: current == index + 1
                                      ? colors.primary
                                      : colors.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary({
    required this.title,
    required this.icon,
    required this.color,
    required this.value,
    required this.detail,
    required this.page,
    required this.desktop,
    required this.progress,
    required this.progressLabel,
  });

  final String title, value, detail;
  final IconData icon;
  final Color color;
  final Widget page;
  final bool desktop;
  final double? progress;
  final String progressLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _open(context, page),
        child: Padding(
          padding: EdgeInsets.all(desktop ? 22 : 16),
          child: Column(
            crossAxisAlignment: desktop
                ? CrossAxisAlignment.stretch
                : CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (desktop)
                    IconBadge(
                      icon: icon,
                      color: color,
                      size: 38,
                      radius: 12,
                      background: color.withValues(alpha: .11),
                    )
                  else
                    Icon(icon, color: color, size: 21),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      title,
                      style: desktop
                          ? theme.textTheme.titleMedium
                          : theme.textTheme.titleSmall,
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: colors.outline,
                    size: 18,
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                value,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontSize: desktop ? 28 : 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 4,
                children: [
                  Text(
                    detail,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                      fontSize: 13,
                    ),
                  ),
                  if (desktop && progress != null)
                    Text(
                      '$progressLabel ${(progress! * 100).floor()}%',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: color,
                      ),
                    ),
                ],
              ),
              if (desktop && progress != null) ...[
                const SizedBox(height: 12),
                LinearProgressIndicator(
                  value: progress,
                  color: color,
                  backgroundColor: color.withValues(alpha: .19),
                  borderRadius: BorderRadius.circular(4),
                  minHeight: 6,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Group extends StatelessWidget {
  const _Group(this.title, this.links, {required this.desktop});
  final bool desktop;
  final String title;
  final List<(String, IconData, Widget, String?)> links;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), colors = theme.colorScheme;
    final accents = [colors.primary, colors.secondary, colors.tertiary];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 3, bottom: 12),
          child: SectionLabel(text: title),
        ),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (final (i, (label, icon, page, description))
                  in links.indexed) ...[
                if (i != 0) const Divider(height: 1, indent: 66, endIndent: 16),
                ListTile(
                  contentPadding: desktop
                      ? const EdgeInsets.symmetric(horizontal: 20, vertical: 12)
                      : const EdgeInsets.fromLTRB(16, 4, 12, 4),
                  horizontalTitleGap: 12,
                  leading: IconBadge(
                    icon: icon,
                    size: 38,
                    radius: 12,
                    background: accents[i % accents.length].withValues(alpha: .11),
                    color: accents[i % accents.length],
                  ),
                  title: Text(label, style: theme.textTheme.titleMedium),
                  subtitle: desktop && description != null
                      ? Text(
                          description,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        )
                      : null,
                  trailing: Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: colors.outline,
                  ),
                  onTap: () => _open(context, page),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
