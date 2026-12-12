part of 'schedule_screen.dart';

class _CourseEntry {
  const _CourseEntry(this.course, this.start, this.end);

  final Course course;
  final int start;
  final int end;
}

class _PlacedCourse {
  const _PlacedCourse({
    required this.day,
    required this.course,
    required this.start,
    required this.end,
    required this.column,
    required this.columns,
  });

  final int day;
  final Course course;
  final int start;
  final int end;
  final int column;
  final int columns;
}

List<_PlacedCourse> _layoutDay(
  int day,
  List<Course> courses,
  List<ScheduleSlot> slots,
) {
  if (courses.isEmpty) return const [];
  final entries =
      courses
          .map(
            (course) => _CourseEntry(
              course,
              _slotIndexFor(course.startSection, slots),
              _slotIndexFor(course.endSection, slots),
            ),
          )
          .toList()
        ..sort((a, b) {
          final start = a.start.compareTo(b.start);
          return start != 0 ? start : a.end.compareTo(b.end);
        });

  final result = <_PlacedCourse>[];
  var cluster = <_CourseEntry>[];
  var clusterEnd = -1;

  void flush() {
    if (cluster.isEmpty) return;
    final columnEnds = <int>[];
    final columns = <int>[];
    for (final entry in cluster) {
      var column = 0;
      while (column < columnEnds.length && columnEnds[column] >= entry.start) {
        column++;
      }
      if (column == columnEnds.length) {
        columnEnds.add(entry.end);
      } else {
        columnEnds[column] = entry.end;
      }
      columns.add(column);
    }
    final columnCount = math.max(1, columnEnds.length);
    for (var index = 0; index < cluster.length; index++) {
      result.add(
        _PlacedCourse(
          day: day,
          course: cluster[index].course,
          start: cluster[index].start,
          end: cluster[index].end,
          column: columns[index],
          columns: columnCount,
        ),
      );
    }
    cluster = <_CourseEntry>[];
  }

  for (final entry in entries) {
    if (cluster.isEmpty || entry.start <= clusterEnd) {
      cluster.add(entry);
      clusterEnd = math.max(clusterEnd, entry.end);
    } else {
      flush();
      clusterEnd = entry.end;
      cluster.add(entry);
    }
  }
  flush();
  return result;
}

int _slotIndexFor(int section, List<ScheduleSlot> slots) {
  for (var index = 0; index < slots.length; index++) {
    if (slots[index].sections.contains(section)) return index;
  }
  if (slots.isEmpty) return 0;
  final fallback = section <= 0 ? 0 : ((section - 1) / 2).floor();
  return fallback.clamp(0, slots.length - 1);
}

class _WeekGrid extends StatefulWidget {
  const _WeekGrid({
    required this.start,
    required this.slots,
    required this.courses,
    required this.onOpen,
    required this.now,
  });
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
  (DateTime, double, int)? _positioned;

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
    _daysScroll.dispose();
    _header.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final slots = widget.slots;
    final today =
        DateUtils.isSameDay(SemesterCalendar.mondayOf(widget.now), widget.start)
        ? widget.now.weekday - 1
        : -1;
    final byDay = [
      for (var day = 1; day <= 7; day++)
        _layoutDay(
          day,
          widget.courses.where((course) => course.day == day).toList(),
          slots,
        ),
    ];
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final axis = 48.0 * scale.clamp(1.0, 1.55);
    final headerHeight = 64.0 * math.max(1.0, scale);
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = constraints.maxWidth - axis;
        final row = math
            .max(
              106.0 * scale,
              (constraints.maxHeight - headerHeight - 1) / slots.length,
            )
            .clamp(100.0, 200.0);
        // Fit whole days in the viewport, allowing conflicting classes to widen one day.
        final visibleDays = (viewport / (78 * math.max(1.0, scale)))
            .floor()
            .clamp(1, 7);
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
        final key = (widget.start, viewport, today);
        if (_positioned != key) {
          _positioned = key;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || !_daysScroll.hasClients || _positioned != key) {
              return;
            }
            // Start on a day boundary and keep today visible even if earlier
            // days expanded to accommodate simultaneous courses.
            var leading = math.max(0, today - (visibleDays - 1) ~/ 2);
            while (leading < today &&
                starts[today + 1] - starts[leading] > viewport) {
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
          final active = i == today;
          final day = widget.start.add(Duration(days: i));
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
                        children: [for (var i = 0; i < 7; i++) header(i)],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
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
                            child: Stack(
                              children: [
                                for (var i = 0; i < 7; i++)
                                  Positioned(
                                    left: starts[i],
                                    top: 0,
                                    bottom: 0,
                                    width: widths[i],
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: i == today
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
                                for (var i = 0; i < slots.length; i++)
                                  Positioned(
                                    top: i * row,
                                    left: 0,
                                    right: 0,
                                    child: const Divider(),
                                  ),
                                for (var i = 0; i < 7; i++)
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
                                          (item.end - item.start + 1) * row - 6,
                                      child: _CourseBlock(
                                        course: item.course,
                                        onTap: () => widget.onOpen(item.course),
                                      ),
                                    ),
                              ],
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
  const _CourseBlock({required this.course, required this.onTap});
  final Course course;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final tone = _courseColors(context, course);
    return Material(
      color: tone.paper,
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
              if (course.room.isNotEmpty)
                Text(
                  course.room,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: tone.ink, fontSize: 11, height: 1.4),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
