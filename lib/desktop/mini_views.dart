part of 'agenda_panel.dart';

class _MiniActions extends StatelessWidget {
  const _MiniActions({this.light = false});
  final bool light;

  @override
  Widget build(BuildContext context) {
    final desktop = context.watch<DesktopController>();
    final color = light
        ? Colors.white
        : Theme.of(context).colorScheme.onSurface;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (label, icon, action) in [
          ('小窗选项', Icons.more_horiz_rounded, desktop.showMiniMenu),
          (
            desktop.topmost ? '取消置顶' : '置顶',
            desktop.topmost ? Icons.push_pin : Icons.push_pin_outlined,
            desktop.pin,
          ),
          if (desktop.layout == MiniLayout.card)
            (
              desktop.expanded ? '收起' : '展开',
              desktop.expanded ? Icons.expand_less : Icons.expand_more,
              desktop.expand,
            ),
          ('回到主窗口', Icons.open_in_full_rounded, desktop.toggleMini),
        ])
          IconButton(
            tooltip: label,
            icon: Icon(icon, size: 17, color: color),
            padding: EdgeInsets.zero,
            style: IconButton.styleFrom(
              minimumSize: const Size(30, 32),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: desktop.busy ? null : action,
          ),
      ],
    );
  }
}

class _MiniBar extends StatelessWidget {
  const _MiniBar(this.now);
  final DateTime now;
  @override
  Widget build(BuildContext context) {
    final desktop = context.watch<DesktopController>();
    final store = context.watch<SettingsStore>();
    final start = store.semesterStart, data = store.schedule;
    final agenda = data == null || start == null
        ? null
        : TodayAgenda(schedule: data, semesterStart: start, now: now);
    final focus =
        agenda?.focus ??
        agenda?.today
            .where((l) => l.status == LessonStatus.unknown)
            .firstOrNull;
    final lesson = focus ?? agenda?.nextClass;
    final date = focus == null ? agenda?.nextClassDate : null;
    final course = lesson?.course;
    final theme = Theme.of(context), colors = theme.colorScheme;
    final left = lesson?.minutesLeft;
    final status = left != null
        ? '${lesson?.status == LessonStatus.active ? '下' : '上'}课 $left 分钟'
        : date != null
        ? '${date.month}/${date.day}'
        : course?.periodLabel ?? '今日';
    return Row(
      children: [
        const SizedBox(width: 12),
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanStart: (_) => desktop.drag(),
            onTap: course != null && start != null
                ? () => desktop.openCourse(
                    course,
                    SemesterCalendar.weekForDate(date ?? now, start),
                  )
                : desktop.toggleMini,
            child: Row(
              children: [
                Icon(Icons.schedule_rounded, size: 18, color: colors.primary),
                const SizedBox(width: 7),
                Flexible(
                  child: Text(
                    status,
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colors.primary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        course?.name ?? (data == null ? '尚未同步课表' : '暂无后续课程'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall,
                      ),
                      if (course != null)
                        Text(
                          [
                            course.timeRange,
                            course.room,
                          ].where((v) => v.isNotEmpty).join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const _MiniActions(),
        const SizedBox(width: 8),
      ],
    );
  }
}

class _MiniWeek extends StatefulWidget {
  const _MiniWeek(this.now);
  final DateTime now;
  @override
  State<_MiniWeek> createState() => _MiniWeekState();
}

class _MiniWeekState extends State<_MiniWeek> {
  int? selected;
  @override
  Widget build(BuildContext context) {
    final desktop = context.watch<DesktopController>();
    final store = context.watch<SettingsStore>();
    final now = widget.now;
    final term = store.schedule?.semester ?? AcademicTerm.current(now);
    final start = store.semesterStart ?? SemesterCalendar.defaultStart(term);
    final limit = TimetableExams.maxWeek(
      store,
      TimetableExams.watch(context, term),
    );
    final week = (selected ?? SemesterCalendar.weekForDate(now, start)).clamp(
      1,
      limit,
    );
    return Column(
      children: [
        Row(
          children: [
            const SizedBox(width: 12),
            IconButton(
              tooltip: '上一周',
              onPressed: week > 1
                  ? () => setState(() => selected = week - 1)
                  : null,
              icon: const Icon(Icons.chevron_left_rounded),
            ),
            TextButton(
              onPressed: () => setState(() => selected = null),
              child: Text('第 $week 周'),
            ),
            IconButton(
              tooltip: '下一周',
              onPressed: week < limit
                  ? () => setState(() => selected = week + 1)
                  : null,
              icon: const Icon(Icons.chevron_right_rounded),
            ),
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: (_) => desktop.drag(),
                child: const SizedBox(
                  height: 45,
                  child: Icon(Icons.drag_indicator, size: 18),
                ),
              ),
            ),
            const _MiniActions(),
            const SizedBox(width: 12),
          ],
        ),
        Expanded(
          child: DesktopReveal(
            value: week,
            child: MiniWeekGrid(now: now, week: week),
          ),
        ),
      ],
    );
  }
}
