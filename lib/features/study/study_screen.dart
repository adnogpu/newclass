import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/storage/settings_store.dart';
import '../../core/ui/app_ui.dart';
import '../calendar/campus_calendar.dart';
import '../classrooms/classrooms.dart';
import '../friends/friends.dart';
import '../report/semester_report.dart';
import '../schedule/insights.dart';
import '../schedule/schedule_preferences.dart';
import '../search/global_search.dart';
import '../tasks/task_store.dart';
import '../tasks/tasks.dart';

class StudyScreen extends StatefulWidget {
  const StudyScreen({super.key});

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
    final settings = context.watch<SettingsStore>();
    final tasks = TaskStore.of(settings);
    final colors = Theme.of(context).colorScheme;
    final now = DateTime.now();
    final stats = settings.schedule == null
        ? null
        : courseStatistics(settings, now);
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
            icon: Icons.checklist_rounded,
            color: colors.primaryContainer,
            foreground: colors.onPrimaryContainer,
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
        icon: Icons.bar_chart_rounded,
        color: colors.secondaryContainer,
        foreground: colors.onSecondaryContainer,
        value: stats == null ? '暂无课表' : '本周剩 ${stats.thisWeek.remaining} 次',
        detail: stats == null
            ? '同步或添加后查看'
            : '学期进度 ${(stats.progress * 100).floor()}%',
        page: const StatisticsPage(),
      ),
    ];
    return SafeArea(
      child: LayoutBuilder(
        builder: (context, bounds) {
          final narrow =
              bounds.maxWidth < MediaQuery.textScalerOf(context).scale(316);
          return ListView(
            key: const PageStorageKey('study'),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              PageHeader(
                title: '学习',
                actions: [
                  IconButton(
                    tooltip: '全局搜索',
                    onPressed: () => showGlobalSearch(context),
                    icon: const Icon(Icons.search_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (narrow)
                Column(
                  spacing: 10,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: summaries,
                )
              else
                IntrinsicHeight(
                  child: Row(
                    spacing: 12,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final card in summaries) Expanded(child: card),
                    ],
                  ),
                ),
              const _Group('日程与自习', [
                ('校历与倒计时', Icons.event_available_outlined, CalendarPage()),
                ('空教室查询', Icons.meeting_room_outlined, ClassroomsPage()),
                ('好友课表', Icons.people_outline_rounded, FriendsPage()),
              ]),
              const _Group('课表与学期', [
                ('课表变动', Icons.swap_horiz_rounded, ChangesPage()),
                ('学期回顾', Icons.auto_stories_outlined, SemesterReportPage()),
                ('课表偏好与学期存档', Icons.tune_rounded, SchedulePreferencesPage()),
              ]),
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

class _Summary extends StatelessWidget {
  const _Summary({
    required this.title,
    required this.icon,
    required this.color,
    required this.foreground,
    required this.value,
    required this.detail,
    required this.page,
  });

  final String title, value, detail;
  final IconData icon;
  final Color color, foreground;
  final Widget page;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme
        .apply(bodyColor: foreground, displayColor: foreground);
    return Material(
      color: color,
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _open(context, page),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Icon(icon, color: foreground, size: 26),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: foreground,
                    size: 20,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(title, style: text.titleMedium),
              const SizedBox(height: 14),
              Text(value, style: text.titleLarge),
              const SizedBox(height: 4),
              Text(detail, style: text.bodySmall),
            ],
          ),
        ),
      ),
    );
  }
}

class _Group extends StatelessWidget {
  const _Group(this.title, this.links);
  final String title;
  final List<(String, IconData, Widget)> links;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), colors = theme.colorScheme;
    final accents = [
      (colors.tertiaryContainer, colors.onTertiaryContainer),
      (colors.secondaryContainer, colors.onSecondaryContainer),
      (colors.primaryContainer, colors.onPrimaryContainer),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 24),
        SectionLabel(text: title),
        const SizedBox(height: 10),
        Material(
          color: colors.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(24),
          clipBehavior: Clip.antiAlias,
          child: LayoutBuilder(
            builder: (context, bounds) {
              final compact =
                  bounds.maxWidth < MediaQuery.textScalerOf(context).scale(270);
              final items = [
                for (final (i, (label, icon, page)) in links.indexed)
                  InkWell(
                    onTap: () => _open(context, page),
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        vertical: compact ? 10 : 18,
                        horizontal: compact ? 14 : 5,
                      ),
                      child: Flex(
                        direction: compact ? Axis.horizontal : Axis.vertical,
                        spacing: 9,
                        children: [
                          IconBadge(
                            icon: icon,
                            background: accents[i].$1,
                            color: accents[i].$2,
                          ),
                          if (compact)
                            Expanded(
                              child: Text(
                                label,
                                style: theme.textTheme.titleSmall,
                              ),
                            )
                          else
                            Text(
                              label,
                              style: theme.textTheme.titleSmall,
                              textAlign: TextAlign.center,
                            ),
                        ],
                      ),
                    ),
                  ),
              ];
              if (compact) return Column(children: items);
              return IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [for (final item in items) Expanded(child: item)],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
