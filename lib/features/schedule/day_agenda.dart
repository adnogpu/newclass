part of 'schedule_screen.dart';

class _TodayHeader extends StatelessWidget {
  const _TodayHeader({
    required this.now,
    required this.agenda,
    required this.sync,
  });

  final DateTime now;
  final TodayAgenda? agenda;
  final Widget sync;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final week = agenda?.week;
    final courses = agenda?.today ?? const <AgendaLesson>[];
    final counts = <LessonStatus, int>{};
    for (final lesson in courses) {
      counts.update(lesson.status, (count) => count + 1, ifAbsent: () => 1);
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
                    '${week != null ? ' · 第 $week 周' : ''}',
                    style: theme.textTheme.titleSmall,
                  ),
                  if (courses.isNotEmpty) ...[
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
                            LessonStatus.active,
                            '进行中',
                            colors.tertiaryContainer,
                            colors.onTertiaryContainer,
                          ),
                          (
                            LessonStatus.upcoming,
                            '未开始',
                            colors.secondaryContainer,
                            colors.onSecondaryContainer,
                          ),
                          (
                            LessonStatus.ended,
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
  const _DayAgenda({super.key, required this.agenda, required this.onOpen});
  final TodayAgenda agenda;
  final void Function(Course, int) onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final focus = agenda.focus;
    final next = agenda.nextClassDate;
    final finished = agenda.finished;
    final afterTerm = agenda.week == null && !agenda.beforeTerm;
    final today = agenda.today;
    final tomorrow = agenda.tomorrow;
    // Unknown times must not push today's classes below tomorrow's preview.
    final timeline = [
      if (today.isNotEmpty) SectionLabel(text: finished ? '今日回顾' : '今日日程'),
      for (final (i, lesson) in today.indexed)
        _AgendaEntry(
          lesson: lesson,
          first: i == 0,
          last: i == today.length - 1,
          onTap: () => onOpen(lesson.course, agenda.week!),
        ),
    ];
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (focus != null)
            _LessonCountdown(
              lesson: focus,
              onTap: () => onOpen(focus.course, agenda.week!),
            )
          else
            Text(
              afterTerm
                  ? '本学期已结束'
                  : agenda.beforeTerm
                  ? '本学期尚未开始'
                  : finished
                  ? '今日课程已全部结束'
                  : today.isEmpty
                  ? '今天没有课程'
                  : '部分课程时间待确认',
              style: theme.textTheme.titleMedium,
            ),
          const SizedBox(height: 16),
          if (!finished) ...timeline,
          if (focus == null && !afterTerm) ...[
            if (tomorrow.isNotEmpty) ...[
              SectionLabel(
                text: '明日课表',
                trailing: StatusBadge(
                  label: switch (agenda.earlyTomorrow) {
                    true => '明天有早八',
                    false => '明天没有早八',
                    null => '早八时间待确认',
                  },
                  background: theme.colorScheme.secondaryContainer,
                  foreground: theme.colorScheme.onSecondaryContainer,
                ),
              ),
              for (final (i, lesson) in tomorrow.indexed)
                _AgendaEntry(
                  lesson: lesson,
                  preview: true,
                  first: i == 0,
                  last: i == tomorrow.length - 1,
                  onTap: () => onOpen(lesson.course, agenda.tomorrowWeek!),
                ),
            ] else ...[
              if (agenda.tomorrowWeek != null)
                const SectionLabel(text: '明天没有课程'),
              if (next != null)
                Text(
                  '下次有课 · ${DateFormat('M月d日').format(next)} 周${_days[next.weekday - 1]}',
                )
              else
                const Text('本学期暂无后续课程'),
            ],
            const SizedBox(height: 16),
          ],
          if (finished) ...timeline,
        ],
      ),
    );
  }
}

class _LessonCountdown extends StatelessWidget {
  const _LessonCountdown({required this.lesson, required this.onTap});

  final AgendaLesson lesson;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tone = _courseColors(context, lesson.course);
    final active = lesson.status == LessonStatus.active;
    final minutes = lesson.minutesLeft!;
    final remaining = [
      if (minutes >= 60) '${minutes ~/ 60} 小时',
      if (minutes % 60 != 0) '${minutes % 60} 分钟',
    ].join(' ');
    final progress = lesson.progress;
    return Material(
      color: tone.paper,
      borderRadius: BorderRadius.circular(22),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '距${active ? '下课' : '上课'}还有 $remaining',
                style: theme.textTheme.titleLarge?.copyWith(color: tone.ink),
              ),
              const SizedBox(height: 6),
              Text(
                [
                  active ? '进行中' : '下一节',
                  lesson.course.name,
                  if (lesson.course.room.isNotEmpty) lesson.course.room,
                ].join(' · '),
                style: theme.textTheme.bodyMedium?.copyWith(color: tone.ink),
              ),
              if (progress != null) ...[
                const SizedBox(height: 12),
                LinearProgressIndicator(
                  value: progress,
                  color: tone.ink,
                  backgroundColor: tone.ink.withValues(alpha: .14),
                  semanticsLabel: '课程进度',
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _AgendaEntry extends StatelessWidget {
  const _AgendaEntry({
    required this.lesson,
    this.preview = false,
    required this.first,
    required this.last,
    required this.onTap,
  });
  final AgendaLesson lesson;
  final bool preview;
  final bool first;
  final bool last;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final course = lesson.course;
    final tone = _courseColors(context, course);
    final times = course.timeRange.split('-');
    final state = lesson.status;
    final hasTime = lesson.time != null;
    final ended = state == LessonStatus.ended;
    final active = state == LessonStatus.active;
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
                            hasTime ? times.first.trim() : course.periodLabel,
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
                        if (hasTime) Text(times.last.trim(), style: muted),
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
                              if (hasTime)
                                Text(course.periodLabel, style: muted)
                              else
                                Text('时间待确认', style: muted),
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
                            preview ? '明日 · ${course.name}' : course.name,
                            style: theme.textTheme.titleLarge?.copyWith(
                              height: 1.35,
                              fontSize: 19,
                              color: ended ? c.onSurfaceVariant : c.onSurface,
                            ),
                          ),
                          if (course.room.isNotEmpty ||
                              course.teacher.isNotEmpty ||
                              course.note.trim().isNotEmpty) ...[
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
                                  (Icons.notes_rounded, course.note.trim()),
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
