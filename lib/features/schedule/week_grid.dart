part of 'schedule_screen.dart';

class _WeekGrid extends StatefulWidget {
  const _WeekGrid({
    required this.start,
    required this.week,
    required this.selectedDate,
    required this.slots,
    required this.courses,
    required this.onOpen,
    required this.now,
  });
  final int week;
  final DateTime? selectedDate;
  final DateTime start;
  final List<ScheduleSlot> slots;
  final List<Course> courses;
  final ValueChanged<Course> onOpen;
  final DateTime now;

  @override
  State<_WeekGrid> createState() => _WeekGridState();
}

class _WeekGridState extends State<_WeekGrid> {
  final _daysScroll = ScrollController(keepScrollOffset: false);
  final _header = ScrollController(keepScrollOffset: false);
  (DateTime, double, int, int)? _positioned;
  final _grid = GlobalKey();
  final _periods = ScrollController(keepScrollOffset: false);
  Timer? _autoScroll;
  Offset? _holdOrigin;

  void _endDrag() {
    _holdOrigin = null;
    _autoScroll?.cancel();
    if (mounted) setState(() => _hover = null);
  }

  void _track(Offset pointer, (int, int)? Function(Offset) cell) {
    // The drag target also receives a move at the initial hold position.
    // Wait for intentional movement before highlighting or scrolling edges.
    if (_holdOrigin case final origin?) {
      if ((pointer - origin).distance <= 12) return;
      _holdOrigin = null;
    }
    _autoScroll?.cancel();
    void highlight() {
      final next = cell(pointer);
      if (_hover != next) setState(() => _hover = next);
    }

    highlight();
    final box = _grid.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final at = box.globalToLocal(pointer);
    double speed(ScrollController controller, double coordinate) {
      final local = coordinate - controller.offset;
      if (local < 30) return -7;
      if (local > controller.position.viewportDimension - 30) return 7;
      return 0;
    }

    final dx = speed(_daysScroll, at.dx), dy = speed(_periods, at.dy);
    if (dx == 0 && dy == 0) return;
    _autoScroll = Timer.periodic(const Duration(milliseconds: 24), (timer) {
      var moved = false;
      for (final (controller, delta) in [(_daysScroll, dx), (_periods, dy)]) {
        if (!controller.hasClients || delta == 0) continue;
        final next = (controller.offset + delta).clamp(
          0.0,
          controller.position.maxScrollExtent,
        );
        if (next == controller.offset) continue;
        controller.jumpTo(next);
        moved = true;
      }
      if (!moved) timer.cancel();
      highlight();
    });
  }

  (int, int)? _hover;

  Future<void> _drop(Course course, int day, int row) async {
    final store = context.read<SettingsStore>();
    if (!widget.courses.contains(course)) return;
    if (course.makeupFrom != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('补课请在课表设置的“调休与补课”中修改')));
      return;
    }
    if (store.edits.dayAdjusted(
      store.editingSemesterStart,
      store.maxWeek,
      widget.week,
      day,
    )) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('目标日期已有调休安排，请先撤销调休或选择其他日期')),
      );
      return;
    }
    final series = store.edits.series(store.originalSchedule)[course.editId];
    if (series == null) return;
    final rawSlots = store.originalSchedule?.slots;
    final slots = rawSlots == null || rawSlots.isEmpty
        ? ScheduleSlot.fallback
        : rawSlots;
    var target = dragScheduleCourse(
      course,
      week: widget.week,
      day: day,
      row: row,
      slots: slots,
    );
    if (target == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('目标时段不足，无法容纳这门课')));
      return;
    }
    if (target.startSection == course.startSection) {
      if (day == course.day) return;
      if (target.timeRange ==
          ScheduleSlot.rangeFor(widget.slots, target.sections)) {
        target = target.copyWith(
          timeRange: ScheduleSlot.rangeFor(slots, target.sections),
        );
      }
    }
    final next = store.edits.move(
      series,
      course.movedFromWeek ?? widget.week,
      target,
    );
    final date = widget.start.add(Duration(days: day - 1));
    final time = store.schedulePreferences
        .effectiveCourse(target, store.originalSchedule)
        .timeRange;
    final saved = await saveScheduleEdits(
      context,
      next,
      move:
          '''${course.name}
调至 ${DateFormat('M月d日').format(date)} 周${_days[day - 1]} ${target.periodLabel} $time
仅修改本次课程，其他周次不变。''',
    );
    if (saved && mounted) {
      final expected = store.edits;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('已调课'),
          action: SnackBarAction(
            label: '撤销',
            onPressed: () async {
              if (expected != store.edits) return;
              try {
                await store.undoScheduleEdit();
              } catch (_) {
                if (mounted) {
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(const SnackBar(content: Text('撤销失败，请重新打开课表')));
                }
              }
            },
          ),
        ),
      );
    }
  }

  @override
  void initState() {
    super.initState();
    _daysScroll.addListener(_follow);
  }

  void _follow() {
    if (_header.hasClients && _header.offset != _daysScroll.offset) {
      _header.jumpTo(_daysScroll.offset);
    }
  }

  @override
  void dispose() {
    _autoScroll?.cancel();
    _periods.dispose();
    _daysScroll.dispose();
    _header.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final slots = widget.slots;
    final preferences = context.watch<SettingsStore>().schedulePreferences;
    final selected = widget.selectedDate;
    final count = preferences.weekends || (selected?.weekday ?? 0) > 5 ? 7 : 5;
    final today =
        DateUtils.isSameDay(SemesterCalendar.mondayOf(widget.now), widget.start)
        ? widget.now.weekday - 1
        : -1;
    final byDay = [
      for (var day = 1; day <= count; day++)
        layoutScheduleDay(
          day,
          widget.courses.where((course) => course.day == day).toList(),
          slots,
        ),
    ];
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final axis = 48.0 * scale.clamp(1.0, 1.55);
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxHeight < 150 * scale;
        final headerHeight = math.min(
          (compact ? 32.0 : 64.0) * math.max(1.0, scale),
          constraints.maxHeight * .5,
        );
        final viewport = constraints.maxWidth - axis;
        final row = math
            .max(
              106.0 * scale,
              (constraints.maxHeight - headerHeight - 1) / slots.length,
            )
            .clamp(100.0, math.max(200.0, 106.0 * scale))
            .toDouble();
        // Fit whole days in the viewport, allowing conflicting classes to widen one day.
        final visibleDays = (viewport / (78 * math.max(1.0, scale)))
            .floor()
            .clamp(1, count);
        final dayWidth = viewport / visibleDays;
        final widths = byDay
            .map(
              (items) => items.fold(
                dayWidth,
                (w, item) => math.max(w, item.columns * 74.0 * scale),
              ),
            )
            .toList();
        final starts = <double>[0];
        for (final width in widths) {
          starts.add(starts.last + width);
        }
        final focus = selected != null
            ? selected.weekday - 1
            : today < count
            ? today
            : -1;
        final key = (widget.start, viewport, focus, count);
        if (_positioned != key) {
          _positioned = key;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || !_daysScroll.hasClients || _positioned != key) {
              return;
            }
            // Start on a day boundary and keep today visible even if earlier
            // days expanded to accommodate simultaneous courses.
            var leading = math.max(0, focus - (visibleDays - 1) ~/ 2);
            while (leading < focus &&
                starts[focus + 1] - starts[leading] > viewport) {
              leading++;
            }
            final target = starts[leading];
            _daysScroll.jumpTo(
              target.clamp(0.0, _daysScroll.position.maxScrollExtent),
            );
            _follow();
          });
        }
        Widget header(int i) {
          final active = i == focus;
          final day = widget.start.add(Duration(days: i));
          if (compact) {
            return SizedBox(
              width: widths[i],
              child: Center(
                child: Text(
                  '周${_days[i]} ${day.day}',
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 12,
                    color: active ? colors.primary : colors.onSurfaceVariant,
                    fontWeight: active ? FontWeight.bold : null,
                  ),
                ),
              ),
            );
          }
          return SizedBox(
            width: widths[i],
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  '周${_days[i]}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: active ? colors.primary : colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 3),
                Container(
                  alignment: Alignment.center,
                  width: 30 * scale,
                  height: 30 * scale,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: active ? colors.primary : null,
                  ),
                  child: Text(
                    '${day.day}',
                    style: TextStyle(
                      color: active ? colors.onPrimary : colors.onSurface,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
          );
        }

        Widget timeCell(ScheduleSlot slot) => SizedBox(
          height: row,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  slot.sections.isEmpty ? slot.label : slot.sections.join('·'),
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
              ),
              if (slot.timeRange.isNotEmpty) ...[
                const SizedBox(height: 5),
                for (final time in slot.timeRange.split('-'))
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      time.trim(),
                      style: TextStyle(
                        fontSize: 11,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ],
          ),
        );
        (int, int)? cell(Offset global) {
          final box = _grid.currentContext?.findRenderObject() as RenderBox?;
          if (box == null) return null;
          final local = box.globalToLocal(global);
          final day = starts.indexWhere((x) => x > local.dx);
          final index = (local.dy / row).floor();
          return day > 0 && index >= 0 && index < slots.length
              ? (day, index)
              : null;
        }

        return Column(
          children: [
            const Divider(),
            SizedBox(
              height: headerHeight,
              child: Row(
                children: [
                  SizedBox(
                    width: axis,
                    child: Center(
                      child: Text(
                        '节次',
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: colors.onSurfaceVariant),
                      ),
                    ),
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      key: const ValueKey('week-dates'),
                      controller: _header,
                      scrollDirection: Axis.horizontal,
                      physics: const NeverScrollableScrollPhysics(),
                      child: Row(
                        children: [for (var i = 0; i < count; i++) header(i)],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                controller: _periods,
                physics: const AlwaysScrollableScrollPhysics(),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: axis,
                      child: Column(
                        children: [for (final slot in slots) timeCell(slot)],
                      ),
                    ),
                    Expanded(
                      child: Scrollbar(
                        controller: _daysScroll,
                        child: SingleChildScrollView(
                          key: const ValueKey('week-days'),
                          controller: _daysScroll,
                          scrollDirection: Axis.horizontal,
                          child: SizedBox(
                            width: starts.last,
                            height: slots.length * row,
                            key: _grid,
                            child: DragTarget<Course>(
                              onWillAcceptWithDetails: (d) =>
                                  widget.courses.contains(d.data),
                              onMove: (d) => _track(d.offset, cell),
                              onLeave: (_) => _endDrag(),
                              onAcceptWithDetails: (d) {
                                final held = _holdOrigin != null;
                                _endDrag();
                                if (held) {
                                  _courseMenu(context, d.data, widget.week);
                                  return;
                                }
                                if (cell(d.offset) case (
                                  final day,
                                  final index,
                                )) {
                                  _drop(d.data, day, index);
                                }
                              },
                              builder: (context, candidates, rejected) => Stack(
                                children: [
                                  for (var i = 0; i < count; i++)
                                    Positioned(
                                      left: starts[i],
                                      top: 0,
                                      bottom: 0,
                                      width: widths[i],
                                      child: GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onLongPressStart: (details) {
                                          final index =
                                              (details.localPosition.dy / row)
                                                  .floor()
                                                  .clamp(0, slots.length - 1);
                                          final start =
                                              context
                                                  .read<SettingsStore>()
                                                  .semesterStart ??
                                              widget.start;
                                          openScheduleEditor(
                                            context,
                                            week: SemesterCalendar.weekForDate(
                                              widget.start,
                                              start,
                                            ),
                                            day: i + 1,
                                            slot: slots[index],
                                          );
                                        },
                                        child: DecoratedBox(
                                          decoration: BoxDecoration(
                                            color: i == focus
                                                ? colors.primary.withValues(
                                                    alpha: 0.045,
                                                  )
                                                : null,
                                            border: Border(
                                              left: BorderSide(
                                                color: colors.outlineVariant
                                                    .withValues(alpha: .55),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  for (var i = 0; i < slots.length; i++)
                                    Positioned(
                                      top: i * row,
                                      left: 0,
                                      right: 0,
                                      child: const Divider(),
                                    ),
                                  for (var i = 0; i < count; i++)
                                    for (final item in byDay[i])
                                      Positioned(
                                        left:
                                            starts[i] +
                                            scheduleCourseLeft(
                                              day: 1,
                                              dayWidth: widths[i],
                                              column: item.column,
                                              columns: item.columns,
                                            ),
                                        top: item.start * row + 3,
                                        width: widths[i] / item.columns - 4,
                                        height:
                                            (item.end - item.start + 1) * row -
                                            6,
                                        child: _CourseBlock(
                                          course: item.course,
                                          onHold: (origin) =>
                                              _holdOrigin = origin,
                                          onTap: () =>
                                              widget.onOpen(item.course),
                                        ),
                                      ),
                                  if (_hover case (final day, final index)
                                      when day <= count)
                                    Positioned(
                                      left: starts[day - 1],
                                      top: row * index,
                                      width: widths[day - 1],
                                      height: row,
                                      child: IgnorePointer(
                                        child: DecoratedBox(
                                          decoration: BoxDecoration(
                                            color: colors.primary.withValues(
                                              alpha: .14,
                                            ),
                                            border: Border.all(
                                              color: colors.primary,
                                              width: 2,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              10,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _CourseBlock extends StatelessWidget {
  const _CourseBlock({
    required this.course,
    required this.onTap,
    required this.onHold,
  });
  final ValueChanged<Offset> onHold;
  final Course course;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final tone = _courseColors(context, course);
    final prefs = context.watch<SettingsStore>().schedulePreferences;
    final block = Material(
      color: tone.paper.withValues(alpha: prefs.opacity),
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(7, 8, 6, 7),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  '${course.flag == 'P' ? '调 · ' : ''}${course.name}',
                  overflow: TextOverflow.ellipsis,
                  maxLines: 8,
                  style: TextStyle(
                    color: tone.ink,
                    fontSize: 13,
                    height: 1.27,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              for (final text in [
                if (prefs.room) course.room,
                if (prefs.teacher) course.teacher,
                if (prefs.note) course.note,
              ])
                if (text.isNotEmpty)
                  Text(
                    text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: tone.ink,
                      fontSize: 11,
                      height: 1.4,
                    ),
                  ),
            ],
          ),
        ),
      ),
    );
    return LongPressDraggable<Course>(
      data: course,
      maxSimultaneousDrags: 1,
      hapticFeedbackOnStart: false,
      onDragStarted: AppHaptics.tap,
      dragAnchorStrategy: (draggable, context, position) {
        onHold(position);
        return Offset.zero;
      },
      feedback: Transform.translate(
        offset: const Offset(-54, -60),
        child: Material(
          color: tone.paper,
          elevation: 5,
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            width: 108,
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Text(
                course.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: tone.ink, fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ),
      ),
      childWhenDragging: Opacity(opacity: .35, child: block),
      child: block,
    );
  }
}
