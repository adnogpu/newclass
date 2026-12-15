import 'dart:async';
import 'dart:math' as math;

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/models/course.dart';
import '../../core/models/schedule_data.dart';
import '../../core/schedule/today_agenda.dart';
import '../../core/storage/settings_store.dart';
import '../../core/ui/app_ui.dart';
import '../../core/ui/campus_drawing.dart';
import '../../data/captcha_ocr.dart';
import '../../data/schedule_api.dart';
import '../../data/schedule_service.dart';
import '../../data/pickup_history.dart';
import '../briefing/briefing.dart';
import '../calendar/campus_calendar.dart';
import '../search/global_search.dart';
import '../tasks/tasks.dart';
import '../weather/campus_weather.dart';
import 'campus_cat.dart';
import 'cat_profile.dart';
import 'home_layout.dart';
import 'schedule_preferences.dart' show pickScheduleDate;
import 'captcha_sheet.dart';
import 'schedule_layout.dart' show dragScheduleCourse;
import 'schedule_tools.dart';

part 'week_grid.dart';
part 'day_agenda.dart';
part 'course_sheets.dart';

double scheduleCourseLeft({
  required int day,
  required double dayWidth,
  required int column,
  required int columns,
}) => (day - 1) * dayWidth + column * (dayWidth / columns) + 2;

/// Only open a reminder that still matches the current account's timetable.
Future<void> showReminderCourse(BuildContext context, Uri uri) async {
  final store = context.read<SettingsStore>();
  final data = store.schedule;
  final start = store.semesterStart;
  final params = uri.queryParameters;
  if (data == null || start == null || params['semester'] != data.semester) {
    return;
  }
  final date = DateTime.tryParse(params['date'] ?? '');
  if (date == null || date.isBefore(start)) return;
  final week = SemesterCalendar.weekForDate(date, start);
  if (week > data.maxWeek ||
      params['week'] != '$week' ||
      params['day'] != '${date.weekday}') {
    return;
  }
  for (final course in data.coursesFor(week: week, day: date.weekday)) {
    if (course.name == params['name'] &&
        course.teacher == params['teacher'] &&
        course.room == params['room'] &&
        '${course.startSection}' == params['start'] &&
        '${course.endSection}' == params['end']) {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (_) => _CourseDetails(course: course, week: week),
      );
      return;
    }
  }
}

class ScheduleScreen extends StatefulWidget {
  const ScheduleScreen({
    super.key,
    this.showToday = false,
    this.active = true,
    this.onPower,
    this.onPickup,
    this.now = DateTime.now,
  });

  final bool showToday;
  final bool active;
  final VoidCallback? onPower;
  final VoidCallback? onPickup;
  final DateTime Function() now;

  @override
  State<ScheduleScreen> createState() => _ScheduleScreenState();
}

class _ScheduleScreenState extends State<ScheduleScreen>
    with WidgetsBindingObserver {
  late final SettingsStore _store;
  late final ScheduleService _scheduleService;
  Timer? _clock;
  late DateTime _previous;
  int _week = 1;
  DateTime? _selectedDate;
  bool _syncing = false;
  bool get _showToday => widget.showToday;

  DateTime? _lastStart;
  ScheduleData? _lastSchedule;

  @override
  void initState() {
    super.initState();
    _store = context.read<SettingsStore>();
    _scheduleService = context.read<ScheduleService>();
    _previous = widget.now();
    _week = _store.currentWeek(_previous);
    _lastStart = _store.semesterStart;
    _lastSchedule = _store.schedule;
    _store.addListener(_onStoreChanged);
    WidgetsBinding.instance.addObserver(this);
    _scheduleTick(_previous);
  }

  void _scheduleTick(DateTime now) {
    _clock?.cancel();
    final elapsed = Duration(
      seconds: now.second,
      milliseconds: now.millisecond,
    );
    _clock = Timer(const Duration(minutes: 1) - elapsed, _refreshClock);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshClock();
    } else if (state == AppLifecycleState.paused) {
      _clock?.cancel();
    }
  }

  void _refreshClock() {
    final now = widget.now();
    _scheduleTick(now);
    if (_showToday || !DateUtils.isSameDay(_previous, now)) {
      setState(() {
        if (_week == _store.currentWeek(_previous)) {
          _week = _store.currentWeek(now);
        }
      });
    }
    _previous = now;
  }

  void _onStoreChanged() {
    if (!mounted) return;
    if (_lastStart == _store.semesterStart &&
        _lastSchedule == _store.schedule) {
      return;
    }
    // A silent refresh can finish after resume while browsing another week.
    final keepSelection =
        !_syncing &&
        _lastSchedule != null &&
        _lastSchedule!.semester == _store.schedule?.semester &&
        _lastStart == _store.semesterStart &&
        _week <= _store.maxWeek &&
        _week != _store.currentWeek(_previous);
    setState(() {
      _lastStart = _store.semesterStart;
      _lastSchedule = _store.schedule;
      _previous = widget.now();
      if (!keepSelection) {
        _week = _store.currentWeek(_previous);
        if (_selectedDate != null &&
            SemesterCalendar.mondayOf(_selectedDate!) !=
                _weekStart(_previous)) {
          _selectedDate = null;
        }
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _store.removeListener(_onStoreChanged);
    _clock?.cancel();
    super.dispose();
  }

  List<ScheduleSlot> get _slots {
    final slots = _store.schedule?.slots ?? const <ScheduleSlot>[];
    return slots.isEmpty ? ScheduleSlot.fallback : slots;
  }

  List<Course> get _weekCourses =>
      _store.schedule?.coursesFor(week: _week) ?? const <Course>[];

  DateTime _weekStart(DateTime now) {
    final start = _store.semesterStart;
    if (_store.schedule == null || start == null) {
      final monday = SemesterCalendar.mondayOf(now);
      return monday.add(Duration(days: (_week - 1) * 7));
    }
    return SemesterCalendar.startOfWeek(start, _week);
  }

  Future<void> _sync() async {
    if (_syncing) return;
    setState(() => _syncing = true);
    var begun = false;
    var succeeded = false;
    var cancelled = false;
    final revision = _store.revision;
    try {
      await _scheduleService.begin();
      begun = true;
      ScheduleData? data;
      try {
        data = await _scheduleService.trySilentSync();
      } on SchedulePausedException {
        rethrow;
      } on ScheduleException catch (error) {
        _snack(error.message);
        return;
      }
      if (data == null && CaptchaOcr.isSupported) {
        // The bundled OCR model handles this CAPTCHA reliably. If a challenge
        // is unreadable or rejected, fetch a fresh one instead of asking the
        // user to solve arithmetic in the middle of a login.
        for (var attempt = 0; attempt < 6 && data == null; attempt++) {
          if (!mounted) return;
          final challenge = await _scheduleService.fetchCaptcha();
          final answer = await CaptchaOcr.solve(challenge.imageBytes);
          if (answer == null) continue;
          try {
            data = await _scheduleService.loginAndSync(
              challenge: challenge,
              answer: '$answer',
            );
          } on CaptchaRejectedException {
            continue;
          }
        }
        if (data == null) {
          _snack('验证码自动识别失败，请重试');
          return;
        }
      } else if (data == null) {
        var challenge = await _scheduleService.fetchCaptcha();
        String? notice;
        while (mounted && data == null) {
          if (!mounted) return;
          final answer = await showCaptchaSheet(
            context,
            challenge,
            notice: notice,
          );
          if (answer == null) {
            cancelled = true;
            return;
          }
          try {
            data = await _scheduleService.loginAndSync(
              challenge: challenge,
              answer: '$answer',
            );
          } on CaptchaRejectedException {
            notice = '验证码错误，请重新输入';
            challenge = await _scheduleService.fetchCaptcha();
          }
        }
      }
      if (data != null) {
        succeeded = true;
        _snack('课表已同步');
      }
    } on SchedulePausedException catch (error) {
      cancelled = true;
      _snack(error.message);
    } on LoginException catch (error) {
      _snack(error.message);
    } on ScheduleException catch (error) {
      _snack(error.message);
    } catch (_) {
      _snack('同步失败，请稍后重试');
    } finally {
      if (!succeeded && !cancelled && _store.revision == revision) {
        await _scheduleService.widgets.setError(schedule: true, failed: true);
      }
      if (begun) {
        try {
          await _scheduleService.end();
        } catch (_) {}
      }
      if (mounted) setState(() => _syncing = false);
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  void _shiftWeek(int delta) {
    final max = _store.maxWeek;
    final next = (_week + delta).clamp(1, max);
    if (next != _week) {
      setState(() {
        _week = next;
        _selectedDate = null;
      });
    }
  }

  Future<void> _pickWeek() async {
    final selected = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _WeekPicker(
        week: _week,
        currentWeek: () => _store.currentWeek(widget.now()),
        count: _store.maxWeek,
      ),
    );
    if (mounted && selected != null) {
      setState(() {
        _week = selected.clamp(1, _store.maxWeek);
        _selectedDate = null;
      });
    }
  }

  Future<void> _pickDate() async {
    final start = _store.semesterStart;
    if (start == null) return;
    final now = widget.now();
    final monday = _weekStart(now);
    final initial =
        _selectedDate ??
        (SemesterCalendar.mondayOf(now) == monday ? now : monday);
    final date = await pickScheduleDate(
      context,
      start,
      _store.maxWeek,
      initial,
    );
    if (mounted && date != null && start == _store.semesterStart) {
      setState(() {
        _week = SemesterCalendar.weekForDate(
          date,
          start,
        ).clamp(1, _store.maxWeek);
        _selectedDate = date;
      });
    }
  }

  Future<void> _undo() async {
    try {
      await _store.undoScheduleEdit();
    } catch (_) {
      _snack('撤销失败，请重新打开课表');
    }
  }

  void _showCourse(Course course, int week) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _CourseDetails(course: course, week: week),
  );

  Widget _emptySchedule(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            IconBadge(
              icon: Icons.event_note_rounded,
              size: 46,
              radius: 17,
              color: colors.onTertiaryContainer,
              background: colors.tertiaryContainer,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _syncing ? '正在同步课表…' : '尚未同步课表',
                    style: theme.textTheme.titleMedium,
                  ),
                  if (!_syncing) ...[
                    const SizedBox(height: 8),
                    FilledButton.tonal(
                      onPressed: _sync,
                      child: const Text('同步课表'),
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

  @override
  Widget build(BuildContext context) {
    final now = widget.now();
    final current = _store.currentWeek(now);
    final schedule = _store.schedule;
    final agenda = schedule == null
        ? null
        : TodayAgenda(
            schedule: schedule,
            semesterStart:
                _store.semesterStart ?? SemesterCalendar.mondayOf(now),
            now: now,
          );
    final colors = Theme.of(context).colorScheme;
    final hasData = schedule != null;
    final first = _weekStart(now);
    final date = DateFormat('M月d日');
    final sync = _syncing
        ? const SizedBox.square(
            dimension: 48,
            child: Center(
              child: SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          )
        : IconButton(
            tooltip: '同步课表',
            onPressed: _sync,
            icon: const Icon(Icons.sync_rounded, size: 22),
          );
    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_showToday)
            _TodayHeader(
              now: now,
              agenda: agenda,
              active: widget.active,
              sync: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: '全局搜索',
                    icon: const Icon(Icons.search_rounded),
                    onPressed: () => showGlobalSearch(context),
                  ),
                  ScheduleTools(week: current, day: now.weekday),
                  sync,
                ],
              ),
            )
          else
            Container(
              margin: const EdgeInsets.fromLTRB(20, 12, 20, 8),
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
              decoration: BoxDecoration(
                color: colors.surfaceContainerLow,
                borderRadius: BorderRadius.circular(24),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (hasData) ...[
                        IconButton(
                          tooltip: '上一周',
                          onPressed: _week > 1 ? () => _shiftWeek(-1) : null,
                          icon: const Icon(Icons.chevron_left_rounded),
                        ),
                        Expanded(
                          child: TextButton.icon(
                            onPressed: _pickWeek,
                            iconAlignment: IconAlignment.end,
                            icon: const Icon(
                              Icons.expand_more_rounded,
                              size: 18,
                            ),
                            label: Text('第 $_week 周'),
                            style: TextButton.styleFrom(
                              minimumSize: const Size(0, 48),
                              textStyle: Theme.of(context)
                                  .textTheme
                                  .titleMedium,
                              foregroundColor: colors.onPrimaryContainer,
                              backgroundColor: colors.primaryContainer,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: '下一周',
                          onPressed: _week < _store.maxWeek
                              ? () => _shiftWeek(1)
                              : null,
                          icon: const Icon(Icons.chevron_right_rounded),
                        ),
                      ] else
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(left: 8),
                            child: Text(
                              '我的课表',
                              style: Theme.of(context).textTheme.headlineSmall,
                            ),
                          ),
                        ),
                      ScheduleTools(
                        week: _week,
                        day: _selectedDate?.weekday ?? now.weekday,
                      ),
                      sync,
                    ],
                  ),
                  if (schedule != null || _store.canUndoScheduleEdit)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 5, 8, 2),
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        spacing: 12,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (schedule != null)
                            Tooltip(
                              message: '按日期浏览',
                              child: TextButton.icon(
                                onPressed: _pickDate,
                                icon: const Icon(
                                  Icons.calendar_month_outlined,
                                  size: 18,
                                ),
                                style: TextButton.styleFrom(
                                  padding: EdgeInsets.zero,
                                  minimumSize: const Size(0, 32),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                label: Text(
                                  '${date.format(first)} – ${date.format(first.add(const Duration(days: 6)))}',
                                ),
                              ),
                            ),
                          if (_store.canUndoScheduleEdit)
                            IconButton(
                              tooltip: '撤销上次修改',
                              onPressed: _undo,
                              icon: const Icon(Icons.undo_rounded),
                            ),
                          if (schedule != null &&
                              schedule.fetchedAt.millisecondsSinceEpoch != 0)
                            Text(
                              '上次同步 ${DateFormat('M.d HH:mm').format(schedule.fetchedAt)}',
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: colors.onSurfaceVariant),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          Expanded(
            child: IndexedStack(
              index: _showToday ? 0 : 1,
              sizing: StackFit.expand,
              children: [
                _DayAgenda(
                  key: ValueKey(DateUtils.dateOnly(now)),
                  agenda: agenda,
                  active: _showToday && widget.active,
                  now: now,
                  onPower: widget.onPower,
                  onPickup: widget.onPickup,
                  empty: agenda == null ? _emptySchedule(context) : null,
                  onOpen: _showCourse,
                ),
                if (agenda == null)
                  SingleChildScrollView(
                    padding: const EdgeInsets.all(20),
                    child: _emptySchedule(context),
                  )
                else
                  ColoredBox(
                    color: colors.surfaceContainerLowest,
                    child: _WeekGrid(
                      start: first,
                      week: _week,
                      selectedDate: _selectedDate,
                      slots: _slots,
                      courses: _weekCourses,
                      onOpen: (course) => _showCourse(course, _week),
                      now: now,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

const _days = ['一', '二', '三', '四', '五', '六', '日'];

// Keep a course's ink and paper colours consistent across both views and its sheet.
({Color paper, Color ink}) _courseColors(BuildContext context, Course course) =>
    scheduleCourseColors(
      course,
      dark: Theme.of(context).brightness == Brightness.dark,
    );
