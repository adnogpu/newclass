part of 'schedule_screen.dart';

class _TodayHeader extends StatelessWidget {
  const _TodayHeader({
    required this.now,
    required this.agenda,
    required this.sync,
    required this.active,
  });

  final DateTime now;
  final TodayAgenda? agenda;
  final Widget sync;
  final bool active;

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
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  LayoutBuilder(
                    builder: (context, constraints) => Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text('今日课表', style: theme.textTheme.headlineSmall),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (constraints.maxWidth >=
                                196 +
                                    MediaQuery.textScalerOf(context).scale(24) *
                                        4)
                              CatEntry(
                                CatScene.forDay(
                                  now,
                                  agenda,
                                  vacation: isVacation(now),
                                ),
                                active: active,
                                now: now,
                                size: 52,
                              ),
                            sync,
                          ],
                        ),
                      ],
                    ),
                  ),
                  Text(
                    "${DateFormat('M月d日').format(now)} 周${_days[now.weekday - 1]}${week != null ? ' · 第 $week 周' : ''}",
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
  const _DayAgenda({
    super.key,
    required this.agenda,
    required this.onOpen,
    required this.active,
    required this.now,
    this.empty,
    this.onPower,
    this.onPickup,
  });
  final TodayAgenda? agenda;
  final void Function(Course, int) onOpen;
  final bool active;
  final DateTime now;
  final Widget? empty;
  final VoidCallback? onPower;
  final VoidCallback? onPickup;

  @override
  Widget build(BuildContext context) {
    final a = agenda;
    return ValueListenableBuilder<HomeLayout>(
      valueListenable: homeLayout,
      builder: (context, layout, _) {
        final hidden = layout.hidden;
        final items = layout.visible.where(
          (m) =>
              !(a == null &&
                  m == HomeModule.timer &&
                  !hidden.contains(HomeModule.agenda)),
        );
        return SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 24),
          child: _HomeColumns(
            children: [
              for (final module in items)
                Padding(
                  key: ValueKey('home-${module.name}'),
                  padding: const EdgeInsets.only(bottom: 12),
                  child: switch (module) {
                    HomeModule.timer =>
                      a == null ? empty! : _countdown(context, a),
                    HomeModule.agenda =>
                      a == null ? empty! : _lessons(context, a),
                    HomeModule.weather => CampusWeather(
                      now: now,
                      agenda: a,
                      active: active,
                    ),
                    HomeModule.briefing => BriefingCard(
                      now: now,
                      active: active,
                    ),
                    HomeModule.tasks => TasksCard(now: now),
                    HomeModule.calendar => CalendarCard(now: now),
                    HomeModule.power => _HomePower(onTap: onPower),
                    HomeModule.pickup => _HomePickup(
                      key: ValueKey(
                        context.select((SettingsStore store) => store.revision),
                      ),
                      active: active,
                      onTap: onPickup,
                    ),
                  },
                ),
              if (items.isEmpty)
                FilledButton.tonalIcon(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => const HomeLayoutPage(),
                    ),
                  ),
                  icon: const Icon(Icons.dashboard_customize_outlined),
                  label: const Text('选择主页内容'),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _countdown(BuildContext context, TodayAgenda agenda) {
    final lesson = agenda.focus;
    if (lesson != null) {
      return _LessonCountdown(
        lesson: lesson,
        week: agenda.week!,
        onTap: () => onOpen(lesson.course, agenda.week!),
      );
    }
    return Text(
      agenda.beforeTerm
          ? '本学期尚未开始'
          : agenda.week == null
          ? '本学期已结束'
          : agenda.finished
          ? '今日课程已全部结束'
          : agenda.today.isEmpty
          ? '今天没有课程'
          : '部分课程时间待确认',
      style: Theme.of(context).textTheme.titleMedium,
    );
  }

  Widget _lessons(BuildContext context, TodayAgenda agenda) {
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
          key: ValueKey((agenda.week, lesson.course)),
          lesson: lesson,
          week: agenda.week!,
          first: i == 0,
          last: i == today.length - 1,
          onTap: () => onOpen(lesson.course, agenda.week!),
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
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
                key: ValueKey((agenda.tomorrowWeek, lesson.course)),
                lesson: lesson,
                week: agenda.tomorrowWeek!,
                preview: true,
                first: i == 0,
                last: i == tomorrow.length - 1,
                onTap: () => onOpen(lesson.course, agenda.tomorrowWeek!),
              ),
          ] else ...[
            if (agenda.tomorrowWeek != null) const SectionLabel(text: '明天没有课程'),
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
    );
  }
}

class _HomeColumns extends StatelessWidget {
  const _HomeColumns({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    Widget column(List<Widget> cards) =>
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: cards);
    return LayoutBuilder(
      builder: (context, bounds) {
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final minWidth = math.max(330.0, 265 * scale);
        if (children.length < 2 || bounds.maxWidth < minWidth * 2 + 16) {
          return column(children);
        }
        // Keep the user's module order, reading down each column.
        final split = (children.length + 1) ~/ 2;
        return Row(
          key: const ValueKey('home-columns'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: column(children.sublist(0, split))),
            const SizedBox(width: 16),
            Expanded(child: column(children.sublist(split))),
          ],
        );
      },
    );
  }
}

void _holdCourse(BuildContext context, Course course, int week) {
  unawaited(AppHaptics.tap());
  unawaited(_courseMenu(context, course, week));
}

class _LessonCountdown extends StatelessWidget {
  const _LessonCountdown({
    required this.lesson,
    required this.week,
    required this.onTap,
  });
  final int week;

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
        enableFeedback: false,
        onLongPress: () => _holdCourse(context, lesson.course, week),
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

class _AgendaEntry extends StatefulWidget {
  const _AgendaEntry({
    super.key,
    required this.week,
    required this.lesson,
    this.preview = false,
    required this.first,
    required this.last,
    required this.onTap,
  });
  final AgendaLesson lesson;
  final int week;
  final bool preview;
  final bool first;
  final bool last;
  final VoidCallback onTap;

  @override
  State<_AgendaEntry> createState() => _AgendaEntryState();
}

class _AgendaEntryState extends State<_AgendaEntry> {
  bool _expanded = true;

  Widget _details(BuildContext context, Course course, Duration duration) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurfaceVariant;
    final content = !_expanded
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(top: 9),
            child: Wrap(
              spacing: 12,
              runSpacing: 6,
              children: [
                for (final (icon, label) in [
                  (Icons.place_outlined, course.room),
                  (Icons.person_outline_rounded, course.teacher),
                  (Icons.notes_rounded, course.note.trim()),
                ])
                  if (label.isNotEmpty)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(icon, color: color, size: 16),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            label,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: color,
                            ),
                          ),
                        ),
                      ],
                    ),
              ],
            ),
          );
    if (duration == Duration.zero) return content;
    return AnimatedSize(
      alignment: Alignment.topLeft,
      duration: duration,
      curve: Curves.easeOutCubic,
      child: SizedBox(width: double.infinity, child: content),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final lesson = widget.lesson;
    final first = widget.first;
    final last = widget.last;
    final course = lesson.course;
    final hasDetails =
        course.room.isNotEmpty ||
        course.teacher.isNotEmpty ||
        course.note.trim().isNotEmpty;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180);
    final tone = _courseColors(context, course);
    final times = course.timeRange.split('-');
    final timeWidth = math.max(
      62.0,
      math.min(108.0, MediaQuery.textScalerOf(context).scale(12) * 4.5),
    );
    final state = lesson.status;
    final hasTime = lesson.time != null;
    final ended = state == LessonStatus.ended;
    final active = state == LessonStatus.active;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: c.onSurfaceVariant,
    );
    return InkWell(
      enableFeedback: false,
      onTap: widget.onTap,
      onLongPress: () => _holdCourse(context, course, widget.week),
      child: Stack(
        children: [
          Positioned(
            left: timeWidth + 12,
            top: first ? 28 : 0,
            bottom: last ? null : 0,
            height: last ? (first ? 0 : 28) : null,
            child: VerticalDivider(width: 1, color: c.outlineVariant),
          ),
          Positioned(
            left: timeWidth + 6,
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
                  width: timeWidth,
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
                              if (hasDetails)
                                Semantics(
                                  expanded: _expanded,
                                  child: IconButton(
                                    tooltip: _expanded ? '收起课程信息' : '展开课程信息',
                                    onPressed: () {
                                      unawaited(AppHaptics.tap());
                                      setState(() => _expanded = !_expanded);
                                    },
                                    icon: AnimatedRotation(
                                      turns: _expanded ? .5 : 0,
                                      duration: duration,
                                      child: const Icon(
                                        Icons.expand_more_rounded,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            widget.preview
                                ? '明日 · ${course.name}'
                                : course.name,
                            style: theme.textTheme.titleLarge?.copyWith(
                              height: 1.35,
                              fontSize: 19,
                              color: ended ? c.onSurfaceVariant : c.onSurface,
                            ),
                          ),
                          if (hasDetails) _details(context, course, duration),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (!last)
            Positioned(
              left: timeWidth + 30,
              right: 0,
              bottom: 0,
              child: const Divider(),
            ),
        ],
      ),
    );
  }
}

class _HomePower extends StatelessWidget {
  const _HomePower({required this.onTap});
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final balance = context.select((SettingsStore store) => store.balance);
    final low = (double.tryParse(balance?.displayDegree ?? '') ?? 30) < 30;
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: Theme.of(context).colorScheme.surfaceContainerLowest,
      child: ListTile(
        onTap: onTap,
        leading: low
            ? const CatEntry(
                CatScene.battery,
                size: 46,
                fallback: IconBadge(icon: Icons.bolt_rounded),
              )
            : const IconBadge(icon: Icons.bolt_rounded),
        title: Text(
          balance == null ? '宿舍电量' : '宿舍剩余 ${balance.displayDegree} 度',
        ),
        subtitle: Text(
          balance == null
              ? '查看宿舍电费'
              : "${DateFormat('M/d HH:mm').format(balance.fetchedAt.toLocal())} 查询 · 读数可能延迟",
        ),
        trailing: const Icon(Icons.chevron_right),
      ),
    );
  }
}

class _HomePickup extends StatefulWidget {
  const _HomePickup({super.key, required this.onTap, required this.active});
  final VoidCallback? onTap;
  final bool active;
  @override
  State<_HomePickup> createState() => _HomePickupState();
}

class _HomePickupState extends State<_HomePickup> with WidgetsBindingObserver {
  int count = 0;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void didUpdateWidget(_HomePickup oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.active && widget.active) _refresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _refresh() async {
    if (!widget.active) return;
    final history = await PickupHistoryStore().load().catchError(
      (_) => <PickupHistoryEntry>[],
    );
    if (!mounted || !widget.active) return;
    final recent = DateTime.now().subtract(const Duration(hours: 24));
    setState(
      () => count = history
          .where(
            (e) =>
                e.group == PickupGroup.available && e.queriedAt.isAfter(recent),
          )
          .length,
    );
  }

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    elevation: 0,
    color: Theme.of(context).colorScheme.surfaceContainerLowest,
    child: ListTile(
      onTap: widget.onTap,
      leading: count > 0
          ? const CatEntry(
              CatScene.meal,
              size: 46,
              fallback: IconBadge(icon: Icons.takeout_dining_outlined),
            )
          : const IconBadge(icon: Icons.takeout_dining_outlined),
      title: const Text('外卖柜'),
      subtitle: Text(count == 0 ? '查看取餐信息' : '最近查询有 $count 单在柜'),
      trailing: const Icon(Icons.chevron_right),
    ),
  );
}
