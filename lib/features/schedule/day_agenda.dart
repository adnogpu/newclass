part of 'schedule_screen.dart';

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

  int? _minutes(String text) {
    final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(text.trim());
    return m == null ? null : int.parse(m[1]!) * 60 + int.parse(m[2]!);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final tone = _courseColors(context, course);
    final times = course.timeRange.split('-');
    final start = times.length == 2 ? _minutes(times.first) : null;
    final end = times.length == 2 ? _minutes(times.last) : null;
    final clock = now.hour * 60 + now.minute;
    final ended = end != null && end <= clock;
    final active =
        start != null && end != null && clock >= start && clock < end;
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
                      color: active ? tone.paper : null,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        active ? 14 : 2,
                        active ? 12 : 6,
                        8,
                        16,
                      ),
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
