import 'dart:async';
import 'dart:math' as math;

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/models/course.dart';
import '../../core/models/schedule_data.dart';
import '../../core/storage/settings_store.dart';
import '../../core/ui/app_ui.dart';
import '../../core/ui/campus_drawing.dart';
import '../../data/captcha_ocr.dart';
import '../../data/schedule_api.dart';
import '../../data/schedule_service.dart';
import 'captcha_sheet.dart';

part 'week_grid.dart';
part 'day_agenda.dart';
part 'course_sheets.dart';

double scheduleCourseLeft({
  required int day,
  required double dayWidth,
  required int column,
  required int columns,
}) => (day - 1) * dayWidth + column * (dayWidth / columns) + 2;

class ScheduleScreen extends StatefulWidget {
  const ScheduleScreen({super.key});

  @override
  State<ScheduleScreen> createState() => _ScheduleScreenState();
}

class _ScheduleScreenState extends State<ScheduleScreen> {
  static const _fallbackSlots = [
    ScheduleSlot(label: '1,2节', sections: [1, 2], timeRange: ''),
    ScheduleSlot(label: '3,4节', sections: [3, 4], timeRange: ''),
    ScheduleSlot(label: '5,6节', sections: [5, 6], timeRange: ''),
    ScheduleSlot(label: '7,8节', sections: [7, 8], timeRange: ''),
    ScheduleSlot(label: '9,10节', sections: [9, 10], timeRange: ''),
  ];

  late final SettingsStore _store;
  late final ScheduleService _scheduleService;
  Timer? _clock;
  int _week = 1;
  bool _syncing = false;
  bool _showToday = false;

  DateTime? _lastStart;
  ScheduleData? _lastSchedule;

  @override
  void initState() {
    super.initState();
    _store = context.read<SettingsStore>();
    _scheduleService = context.read<ScheduleService>();
    if (_store.hasSchedule) {
      _week = _store.currentWeek(DateTime.now());
    }
    _lastStart = _store.semesterStart;
    _lastSchedule = _store.schedule;
    _store.addListener(_onStoreChanged);
    var previous = DateTime.now();
    _clock = Timer.periodic(const Duration(minutes: 1), (_) {
      final now = DateTime.now();
      if (_showToday || !DateUtils.isSameDay(previous, now)) {
        setState(() {
          if (_week == _store.currentWeek(previous)) {
            _week = _store.currentWeek(now);
          }
        });
      }
      previous = now;
    });
  }

  void _onStoreChanged() {
    if (!mounted) return;
    if (_lastStart == _store.semesterStart &&
        _lastSchedule == _store.schedule) {
      return;
    }
    setState(() {
      _lastStart = _store.semesterStart;
      _lastSchedule = _store.schedule;
      _week = _store.currentWeek(DateTime.now());
    });
  }

  @override
  void dispose() {
    _store.removeListener(_onStoreChanged);
    _clock?.cancel();
    super.dispose();
  }

  List<ScheduleSlot> get _slots {
    final slots = _store.schedule?.slots ?? const <ScheduleSlot>[];
    return slots.isEmpty ? _fallbackSlots : slots;
  }

  List<Course> get _weekCourses =>
      _store.schedule?.coursesFor(week: _week) ?? const <Course>[];

  DateTime get _weekStart {
    final monday = SemesterCalendar.mondayOf(DateTime.now());
    final start = _store.semesterStart;
    if (_store.schedule == null || start == null) {
      return monday.add(Duration(days: (_week - 1) * 7));
    }
    return SemesterCalendar.startOfWeek(start, _week);
  }

  Future<void> _sync() async {
    if (_syncing) return;
    setState(() => _syncing = true);
    var begun = false;
    try {
      await _scheduleService.begin();
      begun = true;
      ScheduleData? data;
      try {
        data = await _scheduleService.trySilentSync();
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
          if (answer == null) return;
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
        _snack('课表已同步');
      }
    } on LoginException catch (error) {
      _snack(error.message);
    } on ScheduleException catch (error) {
      _snack(error.message);
    } catch (_) {
      _snack('同步失败，请稍后重试');
    } finally {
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
      });
    }
  }

  Future<void> _pickWeek() async {
    final selected = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _WeekPicker(
        week: _week,
        current: _store.currentWeek(DateTime.now()),
        count: _store.maxWeek,
      ),
    );
    if (mounted && selected != null) setState(() => _week = selected);
  }

  void _showCourse(Course course) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _CourseDetails(course: course),
  );

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final current = _store.currentWeek(now);
    final schedule = _store.schedule;
    final today = [...?schedule?.coursesFor(week: current, day: now.weekday)]
      ..sort((a, b) => a.startSection.compareTo(b.startSection));
    final colors = Theme.of(context).colorScheme;
    final hasData = schedule != null;
    final first = _weekStart;
    final date = DateFormat('M月d日');
    final compact =
        MediaQuery.sizeOf(context).width < 380 ||
        MediaQuery.textScalerOf(context).scale(14) > 17;
    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(compact ? 6 : 12, 12, 8, 10),
            child: Row(
              children: [
                if (!_showToday && hasData)
                  Expanded(
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: '上一周',
                          onPressed: _week > 1 ? () => _shiftWeek(-1) : null,
                          icon: const Icon(Icons.chevron_left_rounded),
                        ),
                        Flexible(
                          fit: FlexFit.loose,
                          child: InkWell(
                            onTap: _pickWeek,
                            borderRadius: BorderRadius.circular(8),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 48),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Flexible(
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(
                                        '第 $_week 周',
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleLarge,
                                      ),
                                    ),
                                  ),
                                  Icon(
                                    Icons.expand_more_rounded,
                                    size: 18,
                                    color: colors.onSurfaceVariant,
                                  ),
                                ],
                              ),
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
                      ],
                    ),
                  )
                else
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(left: 10),
                      child: Text(
                        _showToday ? '今日课程' : '我的课表',
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                    ),
                  ),

                if (!_showToday && hasData) const SizedBox(width: 4),
                TextButton(
                  onPressed: () => setState(() => _showToday = !_showToday),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!compact) ...[
                        Icon(
                          _showToday
                              ? Icons.calendar_view_week_outlined
                              : Icons.view_agenda_outlined,
                          size: 18,
                        ),
                        const SizedBox(width: 6),
                      ],
                      Text(_showToday ? '本周' : '今日'),
                    ],
                  ),
                ),
                if (_syncing)
                  const SizedBox.square(
                    dimension: 48,
                    child: Center(
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        constraints: BoxConstraints.tightFor(
                          width: 20,
                          height: 20,
                        ),
                      ),
                    ),
                  )
                else
                  IconButton(
                    tooltip: '同步课表',
                    onPressed: _sync,
                    icon: const Icon(Icons.sync_rounded, size: 22),
                  ),
              ],
            ),
          ),
          if (hasData)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 12,
                runSpacing: 4,
                children: [
                  Text(
                    _showToday
                        ? '${date.format(now)} 周${_days[now.weekday - 1]}  ·  第 $current 周'
                        : '${date.format(first)} – ${date.format(first.add(const Duration(days: 6)))}',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  Text(
                    _showToday
                        ? '共 ${today.length} 节课'
                        : '上次同步 ${DateFormat('M.d HH:mm').format(schedule.fetchedAt)}',
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: colors.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          Expanded(
            child: !hasData || (_showToday && today.isEmpty)
                ? Center(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const CampusDrawing(),
                          const SizedBox(height: 24),
                          Text(
                            hasData
                                ? '今天没有课程'
                                : _syncing
                                ? '正在同步课表…'
                                : '尚未同步课表',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 20),
                          if (!hasData && !_syncing)
                            FilledButton(
                              onPressed: _sync,
                              child: const Text('同步课表'),
                            ),
                        ],
                      ),
                    ),
                  )
                : _showToday
                ? _DayAgenda(now: now, courses: today, onOpen: _showCourse)
                : _WeekGrid(
                    start: first,
                    slots: _slots,
                    courses: _weekCourses,
                    onOpen: _showCourse,
                    now: now,
                  ),
          ),
        ],
      ),
    );
  }
}

const _days = ['一', '二', '三', '四', '五', '六', '日'];

// Keep a course's ink and paper colours consistent across both views and its sheet.
({Color paper, Color ink}) _courseColors(BuildContext context, Course course) {
  const swatches = [
    (0xFFDFE9FF, 0xFF2548A0, 0xFF233762, 0xFFCEE0FF),
    (0xFFDAF0E7, 0xFF125E4D, 0xFF173E37, 0xFFB0EDDA),
    (0xFFFFE5D4, 0xFF933E18, 0xFF513123, 0xFFFFD1AE),
    (0xFFEAE3FC, 0xFF594499, 0xFF3A2F58, 0xFFE0D1FF),
    (0xFFFFE1E9, 0xFF8F3553, 0xFF502C3E, 0xFFFFCADB),
    (0xFFFAEDBC, 0xFF765414, 0xFF483E22, 0xFFFFE59F),
  ];
  final s = swatches[course.name.hashCode % swatches.length];
  final dark = Theme.of(context).brightness == Brightness.dark;
  return (paper: Color(dark ? s.$3 : s.$1), ink: Color(dark ? s.$4 : s.$2));
}
