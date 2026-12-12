part of 'schedule_screen.dart';

int? _minutes(String text) {
  final match = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(text.trim());
  if (match == null) return null;
  return int.parse(match[1]!) * 60 + int.parse(match[2]!);
}

enum _CourseStatus { unknown, upcoming, active, ended }

_CourseStatus _courseStatus(
  DateTime now, {
  required int? start,
  required int? end,
}) {
  final clock = now.hour * 60 + now.minute;
  if (end != null && end <= clock) return _CourseStatus.ended;
  if (start != null && end != null && clock >= start) {
    return _CourseStatus.active;
  }
  if (start != null && clock < start) return _CourseStatus.upcoming;
  return _CourseStatus.unknown;
}

class _TodayHeader extends StatelessWidget {
  const _TodayHeader({
    required this.now,
    required this.week,
    required this.courses,
    required this.sync,
    required this.hasSchedule,
  });

  final DateTime now;
  final int week;
  final List<Course> courses;
  final Widget sync;
  final bool hasSchedule;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final counts = <_CourseStatus, int>{};
    for (final course in courses) {
      final times = course.timeRange.split('-');
      if (times.length != 2) continue;
      final status = _courseStatus(
        now,
        start: _minutes(times.first),
        end: _minutes(times.last),
      );
      counts.update(status, (count) => count + 1, ifAbsent: () => 1);
    }
    return Container(
      margin: const EdgeInsets.fromLTRB(20, 12, 20, 6),
      decoration: BoxDecoration(
        color: colors.primaryContainer.withValues(alpha: .55),
        borderRadius: BorderRadius.circular(28),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(28),
        child: Stack(
          children: [
            const PositionedDirectional(
              end: -9,
              bottom: -5,
              width: 148,
              child: ExcludeSemantics(
                child: Opacity(opacity: .23, child: CampusDrawing()),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 8, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '今日课表',
                          style: theme.textTheme.headlineSmall,
                        ),
                      ),
                      sync,
                    ],
                  ),
                  Text(
                    '${DateFormat('M月d日').format(now)} 周${_days[now.weekday - 1]}'
                    '${hasSchedule ? ' · 第 $week 周' : ''}',
                    style: theme.textTheme.titleSmall,
                  ),
                  if (hasSchedule && courses.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        StatusBadge(
                          label: '${courses.length} 节课',
                          background: colors.surfaceContainerLowest,
                          foreground: colors.onSurface,
                        ),
                        for (final (status, label, surface, ink) in [
                          (
                            _CourseStatus.active,
                            '进行中',
                            colors.tertiaryContainer,
                            colors.onTertiaryContainer,
                          ),
                          (
                            _CourseStatus.upcoming,
                            '未开始',
                            colors.secondaryContainer,
                            colors.onSecondaryContainer,
                          ),
                          (
                            _CourseStatus.ended,
                            '已结束',
                            colors.surfaceContainerHighest,
                            colors.onSurfaceVariant,
                          ),
                        ])
                          if (counts[status] case final int count)
                            StatusBadge(
                              label: '$label $count',
                              background: surface,
                              foreground: ink,
                            ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DayAgenda extends StatelessWidget {
  const _DayAgenda({
    required this.now,
    required this.courses,
    required this.onOpen,
  });
  final DateTime now;
  final List<Course> courses;
  final ValueChanged<Course> onOpen;

  @override
  Widget build(BuildContext context) => ListView.builder(
    padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
    itemCount: courses.length,
    itemBuilder: (context, i) => _AgendaEntry(
      course: courses[i],
      now: now,
      first: i == 0,
      last: i == courses.length - 1,
      onTap: () => onOpen(courses[i]),
    ),
  );
}

class _AgendaEntry extends StatelessWidget {
  const _AgendaEntry({
    required this.course,
    required this.now,
    required this.first,
    required this.last,
    required this.onTap,
  });
  final Course course;
  final DateTime now;
  final bool first;
  final bool last;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final tone = _courseColors(context, course);
    final times = course.timeRange.split('-');
    final start = times.length == 2 ? _minutes(times.first) : null;
    final end = times.length == 2 ? _minutes(times.last) : null;
    final state = _courseStatus(now, start: start, end: end);
    final ended = state == _CourseStatus.ended;
    final active = state == _CourseStatus.active;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: c.onSurfaceVariant,
    );
    return InkWell(
      onTap: onTap,
      child: Stack(
        children: [
          Positioned(
            left: 74,
            top: first ? 28 : 0,
            bottom: last ? null : 0,
            height: last ? (first ? 0 : 28) : null,
            child: VerticalDivider(width: 1, color: c.outlineVariant),
          ),
          Positioned(
            left: 68,
            top: 22,
            child: Container(
              width: 13,
              height: 13,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: ended ? c.outline : tone.ink,
                border: Border.all(color: c.surface, width: 2),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 62,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 5),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            start == null
                                ? course.periodLabel
                                : times.first.trim(),
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: active
                                  ? c.primary
                                  : ended
                                  ? c.onSurfaceVariant
                                  : c.onSurface,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                        if (end != null) Text(times.last.trim(), style: muted),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 30),
                Expanded(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: active
                          ? tone.paper
                          : Color.alphaBlend(
                              tone.paper.withValues(alpha: ended ? .19 : .48),
                              c.surfaceContainerLowest,
                            ),
                      border: Border.all(
                        color: active
                            ? tone.ink.withValues(alpha: .14)
                            : c.outlineVariant,
                      ),
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (start != null)
                                Text(course.periodLabel, style: muted),
                              if (active)
                                StatusBadge(
                                  label: '进行中',
                                  background: tone.ink,
                                  foreground: tone.paper,
                                ),
                              if (ended) Text('已结束', style: muted),
                              if (course.flag == 'P')
                                Text(
                                  '调课',
                                  style: muted?.copyWith(color: c.tertiary),
                                ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            course.name,
                            style: theme.textTheme.titleLarge?.copyWith(
                              height: 1.35,
                              fontSize: 19,
                              color: ended ? c.onSurfaceVariant : c.onSurface,
                            ),
                          ),
                          if (course.room.isNotEmpty ||
                              course.teacher.isNotEmpty) ...[
                            const SizedBox(height: 9),
                            Wrap(
                              spacing: 12,
                              runSpacing: 6,
                              children: [
                                for (final (icon, label) in [
                                  (Icons.place_outlined, course.room),
                                  (
                                    Icons.person_outline_rounded,
                                    course.teacher,
                                  ),
                                ])
                                  if (label.isNotEmpty)
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          icon,
                                          color: c.onSurfaceVariant,
                                          size: 16,
                                        ),
                                        const SizedBox(width: 4),
                                        Flexible(
                                          child: Text(
                                            label,
                                            style: theme.textTheme.bodyMedium
                                                ?.copyWith(
                                                  color: c.onSurfaceVariant,
                                                ),
                                          ),
                                        ),
                                      ],
                                    ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (!last)
            const Positioned(left: 92, right: 0, bottom: 0, child: Divider()),
        ],
      ),
    );
  }
}
