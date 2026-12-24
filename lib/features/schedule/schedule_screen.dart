import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/models/course.dart';
import '../../core/models/academic_term.dart';
import '../../core/models/schedule_data.dart';
import '../../core/schedule/today_agenda.dart';
import '../../core/schedule/schedule_lessons.dart' show lessonTime;
import '../../core/storage/settings_store.dart';
import '../../core/ui/app_ui.dart';
import '../../core/ui/clocktower_art.dart';
import '../../data/captcha_ocr.dart';
import '../../data/schedule_api.dart';
import '../../data/academic_service.dart';
import '../../data/exam_refresh.dart';
import '../../data/schedule_service.dart';
import '../../data/pickup_history.dart';
import '../../desktop/agenda_panel.dart';
import '../../desktop/desktop_controller.dart';
import '../../desktop/desktop_motion.dart';
import '../briefing/briefing.dart';
import '../calendar/campus_calendar.dart';
import '../campus/campus_map.dart';
import '../search/global_search.dart';
import '../tasks/tasks.dart';
import '../weather/campus_weather.dart';
import 'campus_cat.dart';
import 'cat_profile.dart';
import 'home_layout.dart';
import 'schedule_preferences.dart' show pickScheduleDate;
import 'captcha_sheet.dart';
import 'schedule_sync_review.dart';
import 'schedule_layout.dart'
    show dragScheduleCourse, ScheduleRows, scheduleCourseAccent;
import 'schedule_tools.dart';
import 'timetable_exams.dart';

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
  int? _lastCurrent;
  DateTime? _selectedDate;
  bool _syncing = false;
  bool get _showToday => widget.showToday;
  ValueNotifier<int>? _syncRequest;
  ValueNotifier<int>? _desktopMinute;
  ValueNotifier<({Course course, int week})?>? _courseRequest;
  final _desktopGrid = GlobalKey<_WeekGridState>();
  Course? _selectedCourse;
  bool _clockPaused = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final desktop = DesktopController.maybeOf(context);
    if (identical(desktop?.syncRequest, _syncRequest) &&
        identical(desktop?.courseRequest, _courseRequest)) {
      return;
    }
    if (_syncRequest != null) _detachDesktop();
    _syncRequest = desktop?.syncRequest;
    _courseRequest = desktop?.courseRequest;
    if (desktop != null) {
      _clock?.cancel();
      _desktopMinute = desktop.minute..addListener(_onDesktopMinute);
      desktop.syncRequest.addListener(_sync);
      desktop.courseRequest.addListener(_queueCourseRequest);
      FocusManager.instance.addEarlyKeyEventHandler(_desktopKey);
      _queueCourseRequest();
    }
  }

  void _onDesktopMinute() {
    if (widget.active) _refreshClock();
  }

  void _detachDesktop() {
    _desktopMinute?.removeListener(_onDesktopMinute);
    _desktopMinute = null;
    _syncRequest?.removeListener(_sync);
    _courseRequest?.removeListener(_queueCourseRequest);
    FocusManager.instance.removeEarlyKeyEventHandler(_desktopKey);
  }

  @override
  void didUpdateWidget(ScheduleScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_desktopMinute != null && !oldWidget.active && widget.active) {
      _refreshClock();
    }
    if (oldWidget.showToday != widget.showToday) _selectedCourse = null;
    if (oldWidget.showToday != widget.showToday ||
        oldWidget.active != widget.active) {
      _queueCourseRequest();
    }
  }

  // A mini-window click can precede the main window's resize and tab change.
  void _queueCourseRequest() {
    if (_courseRequest?.value == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.active || _showToday) return;
      final request = _courseRequest?.value;
      if (request == null) return;
      _courseRequest!.value = null;
      final (:course, :week) = request;
      if (_store.schedule?.coursesFor(week: week).contains(course) != true) {
        _snack('课表已更新，请重新选择课程');
        return;
      }
      setState(() {
        _week = week;
        _selectedDate = _weekStart(widget.now())
            .add(Duration(days: course.day - 1));
        _selectedCourse = course;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !widget.active || _selectedCourse != course) return;
        _desktopGrid.currentState?.revealCourse(course);
        if (context.size!.width < _panelBreakpoint) {
          _closeCourse();
          _showCourse(course, week);
        }
      });
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  static const _panelBreakpoint = 1000.0;

  // Navigation can retain focus after switching tabs with the mouse.
  KeyEventResult _desktopKey(KeyEvent event) {
    if (!widget.active ||
        event is! KeyDownEvent ||
        ModalRoute.of(context)?.isCurrent == false) {
      return KeyEventResult.ignored;
    }
    if (FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<EditableText>() !=
        null) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isShiftPressed || keyboard.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    if (keyboard.isControlPressed &&
        !keyboard.isAltPressed &&
        key == LogicalKeyboardKey.keyK) {
      showGlobalSearch(context);
    } else if (keyboard.isAltPressed &&
        !keyboard.isControlPressed &&
        !_showToday &&
        _store.schedule != null &&
        (key == LogicalKeyboardKey.arrowLeft ||
            key == LogicalKeyboardKey.arrowRight)) {
      _shiftWeek(key == LogicalKeyboardKey.arrowLeft ? -1 : 1);
    } else if (key == LogicalKeyboardKey.escape) {
      if (_desktopGrid.currentState?.cancelDrag() == true) {
        return KeyEventResult.handled;
      }
      if (_selectedCourse == null) return KeyEventResult.ignored;
      _closeCourse();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  void _closeCourse() => setState(() => _selectedCourse = null);

  DateTime? _lastStart;
  ScheduleData? _lastSchedule;

  @override
  void initState() {
    super.initState();
    _store = context.read<SettingsStore>();
    _scheduleService = context.read<ScheduleService>();
    _previous = widget.now();
    _week = _displayWeek(_previous);
    _lastStart = _store.semesterStart;
    _lastSchedule = _store.schedule;
    _store.addListener(_onStoreChanged);
    WidgetsBinding.instance.addObserver(this);
    _clockPaused = _suspended(WidgetsBinding.instance.lifecycleState);
    _scheduleTick(_previous);
  }

  bool _suspended(AppLifecycleState? state) =>
      state == AppLifecycleState.hidden || state == AppLifecycleState.paused;

  void _scheduleTick(DateTime now) {
    _clock?.cancel();
    if (_clockPaused || _desktopMinute != null) return;
    final elapsed = Duration(
      seconds: now.second,
      milliseconds: now.millisecond,
    );
    _clock = Timer(const Duration(minutes: 1) - elapsed, _refreshClock);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_suspended(state)) {
      _clockPaused = true;
      _clock?.cancel();
      _desktopGrid.currentState?.cancelDrag();
    } else if (state == AppLifecycleState.resumed ||
        (_clockPaused && state == AppLifecycleState.inactive)) {
      _clockPaused = false;
      if (_desktopMinute == null) _refreshClock();
    }
  }

  void _refreshClock() {
    final now = widget.now();
    _scheduleTick(now);
    final newDay = !DateUtils.isSameDay(_previous, now);
    if (_showToday || _syncRequest != null || newDay) {
      setState(() {
        if (newDay && _week == _displayWeek(_previous)) {
          final current = _displayWeek(now);
          if (_week != current) _selectedCourse = null;
          _week = current;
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
        _week <= _maxWeek &&
        _week != _displayWeek(_previous);
    setState(() {
      _selectedCourse = null;
      _lastStart = _store.semesterStart;
      _lastSchedule = _store.schedule;
      _previous = widget.now();
      if (!keepSelection) {
        _week = _displayWeek(_previous);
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
    if (_syncRequest != null) _detachDesktop();
    _store.removeListener(_onStoreChanged);
    _clock?.cancel();
    super.dispose();
  }

  String get _term =>
      _store.schedule?.semester ?? AcademicTerm.current(widget.now());
  DateTime? get _displayStart {
    if (_store.schedule != null) return _store.semesterStart;
    final data = context.read<AcademicService?>()?.cachedExams(_term);
    if (data == null || !data.exams.any((exam) => exam.start != null)) {
      return null;
    }
    return _store.semesterStart ?? SemesterCalendar.defaultStart(_term);
  }

  int get _maxWeek => TimetableExams.maxWeek(
    _store,
    context.read<AcademicService?>()?.cachedExams(_term),
  );

  int _displayWeek(DateTime now) {
    final start = _displayStart;
    if (start == null) return 1;
    return SemesterCalendar.weekForDate(now, start).clamp(1, _maxWeek);
  }

  List<ScheduleSlot> get _slots {
    final slots = _store.schedule?.slots ?? const <ScheduleSlot>[];
    return slots.isEmpty ? ScheduleSlot.fallback : slots;
  }

  List<Course> get _weekCourses =>
      _store.schedule?.coursesFor(week: _week) ?? const <Course>[];

  DateTime _weekStart(DateTime now) {
    final start = _displayStart;
    if (start == null) {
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
      if (await _scheduleService.joinDailySync((review) async {
        if (!mounted || revision != _store.revision) return false;
        return await reviewSchedule(context, review) && mounted;
      })) {
        if (_store.revision == revision) _snack('课表已同步');
        return;
      }
      if (!mounted || _store.revision != revision) return;
      await _scheduleService.begin();
      begun = true;
      try {
        var data = await _scheduleService.trySilentSync();
        const limit = ScheduleService.maxCaptchaAttempts;
        String? notice;
        for (var attempt = 0; data == null && attempt < limit; attempt++) {
          if (!mounted || revision != _store.revision) return;
          final challenge = await _scheduleService.fetchCaptcha();
          if (!mounted || revision != _store.revision) return;
          final automatic = CaptchaOcr.isSupported && attempt < limit - 1;
          final answer = automatic
              ? await CaptchaOcr.solve(challenge.imageBytes)
              : await showCaptchaSheet(context, challenge, notice: notice);
          if (answer == null) {
            if (automatic) continue;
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
          }
        }
        if (data == null) throw const LoginException('验证码多次错误，请稍后再试');
      } on ScheduleReviewRequired catch (review) {
        cancelled = true;
        if (!mounted ||
            revision != _store.revision ||
            !await reviewSchedule(context, review)) {
          return;
        }
        if (!mounted || revision != _store.revision) return;
        await _scheduleService.confirm(review);
      }
      succeeded = true;
      _snack('课表已同步');
    } on SchedulePausedException catch (error) {
      cancelled = true;
      _snack(error.message);
    } on ScheduleException catch (error) {
      _snack(error.message);
    } on StateError {
      _snack('账号或课表已变化，请重新同步');
    } catch (_) {
      _snack('同步失败，请稍后重试');
    } finally {
      if (begun) {
        try {
          if (!succeeded && !cancelled && _store.revision == revision) {
            await _scheduleService.reportFailure();
          }
        } catch (_) {}
        try {
          await _scheduleService.end();
        } catch (_) {}
      }
      if (mounted && succeeded && _store.revision == revision) {
        // First login creates the session. Start only after releasing the timetable lease.
        final academic = context.read<AcademicService?>();
        if (academic != null) {
          unawaited(refreshDailyExams(academic, clock: widget.now));
        }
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
    final max = _maxWeek;
    final next = (_week + delta).clamp(1, max);
    if (next != _week) {
      _desktopGrid.currentState?.cancelDrag();
      setState(() {
        _selectedCourse = null;
        _week = next;
        _selectedDate = null;
      });
    }
  }

  Future<void> _pickWeek() async {
    final picker = _WeekPicker(
      week: _week,
      currentWeek: () => _displayWeek(widget.now()),
      count: _maxWeek,
      term: _term,
    );
    final selected = _syncRequest != null
        ? await showDialog<int>(
            context: context,
            builder: (_) => Dialog(child: SizedBox(width: 460, child: picker)),
          )
        : await showModalBottomSheet<int>(
            context: context,
            isScrollControlled: true,
            sheetAnimationStyle: _sheetMotion(context),
            builder: (_) => picker,
          );
    if (mounted && selected != null) {
      setState(() {
        _selectedCourse = null;
        _week = selected.clamp(1, _maxWeek);
        _selectedDate = null;
      });
    }
  }

  Future<void> _pickDate() async {
    final start = _displayStart;
    if (start == null) return;
    final now = widget.now();
    final monday = _weekStart(now);
    final initial =
        _selectedDate ??
        (SemesterCalendar.mondayOf(now) == monday ? now : monday);
    final date = await pickScheduleDate(context, start, _maxWeek, initial);
    if (mounted && date != null && start == _displayStart) {
      setState(() {
        _selectedCourse = null;
        _week = SemesterCalendar.weekForDate(date, start).clamp(1, _maxWeek);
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

  void _showCourse(Course course, int week) =>
      showCourseDetails(context, course, week);

  Widget _desktopToolbar(
    double width,
    DateTime now,
    DateTime first,
    Widget sync,
    ScheduleTools tools,
    VoidCallback toggleMini,
  ) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final roomy =
        width >= 860 && MediaQuery.textScalerOf(context).scale(14) < 22;
    final date = DateFormat('M月d日');
    final canBrowse =
        !_showToday &&
        (_store.schedule != null ||
            (context
                    .read<AcademicService?>()
                    ?.cachedExams(AcademicTerm.current(now))
                    ?.exams
                    .isNotEmpty ??
                false));
    final title = _showToday ? '今日安排' : '周课表';
    final range = _showToday
        ? '${date.format(now)}  星期${_days[now.weekday - 1]}'
        : '${date.format(first)} – ${date.format(first.add(const Duration(days: 6)))}';
    void add() => openScheduleEditor(context, week: tools.week, day: tools.day);
    final actions = Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: roomy ? 6 : 0,
      children: [
        if (roomy)
          SizedBox(
            width: width > 1050 ? 204 : 154,
            height: 38,
            child: Material(
              color: colors.surfaceContainerLowest,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: BorderSide(color: colors.outlineVariant),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => showGlobalSearch(context),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      Icon(
                        Icons.search_rounded,
                        size: 19,
                        color: colors.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '搜索',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                      Text(
                        'Ctrl + K',
                        style: TextStyle(
                          fontSize: 11,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          )
        else
          IconButton(
            tooltip: '搜索 (Ctrl+K)',
            onPressed: () => showGlobalSearch(context),
            icon: const Icon(Icons.search_rounded),
          ),
        if (_store.canUndoScheduleEdit)
          IconButton(
            tooltip: '撤销上次修改',
            onPressed: _undo,
            icon: const Icon(Icons.undo_rounded),
          ),
        sync,
        IconButton(
          tooltip: '课表小窗',
          onPressed: toggleMini,
          icon: const Icon(Icons.picture_in_picture_alt_rounded, size: 20),
        ),
        tools,
        if (roomy)
          FilledButton.icon(
            onPressed: add,
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('添加课程'),
            style: FilledButton.styleFrom(
              minimumSize: const Size(102, 40),
              padding: const EdgeInsets.symmetric(horizontal: 14),
            ),
          )
        else
          IconButton(
            tooltip: '添加课程',
            onPressed: add,
            icon: const Icon(Icons.add_rounded),
          ),
      ],
    );
    final browse = Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (!canBrowse || roomy)
          Padding(
            padding: const EdgeInsets.only(right: 18),
            child: Text(
              title,
              style: theme.textTheme.titleLarge?.copyWith(fontSize: 23),
            ),
          ),
        if (canBrowse) ...[
          IconButton(
            tooltip: '上一周 (Alt+←)',
            onPressed: _week > 1 ? () => _shiftWeek(-1) : null,
            icon: const Icon(Icons.chevron_left_rounded, size: 21),
          ),
          DesktopReveal(
            value: _week,
            distance: 6,
            child: TextButton.icon(
              onPressed: _pickWeek,
              iconAlignment: IconAlignment.end,
              icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 17),
              label: Text('第 $_week 周', style: theme.textTheme.titleMedium),
              style: TextButton.styleFrom(
                minimumSize: const Size(96, 38),
                padding: const EdgeInsets.symmetric(horizontal: 5),
              ),
            ),
          ),
          IconButton(
            tooltip: '下一周 (Alt+→)',
            onPressed: _week < _maxWeek ? () => _shiftWeek(1) : null,
            icon: const Icon(Icons.chevron_right_rounded, size: 21),
          ),
          if (width > 525)
            TextButton(
              onPressed: () => setState(() {
                _week = _displayWeek(widget.now());
                _selectedDate = null;
                _selectedCourse = null;
              }),
              child: const Text('本周'),
            ),
        ],
      ],
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(
        roomy ? 24 : 12,
        roomy ? 16 : 8,
        roomy ? 24 : 12,
        roomy ? 14 : 8,
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        runSpacing: 4,
        children: [
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              browse,
              if (roomy)
                InkWell(
                  onTap: canBrowse ? _pickDate : null,
                  child: DesktopReveal(
                    value: range,
                    distance: 6,
                    child: Text(
                      range,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          actions,
        ],
      ),
    );
  }

  Widget _refreshable(Widget child) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return RefreshIndicator.noSpinner(onRefresh: _sync, child: child);
    }
    return RefreshIndicator(
      onRefresh: _sync,
      semanticsLabel: '下拉同步课表',
      child: child,
    );
  }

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
                  if (_syncing)
                    const LoadingPlaceholder(label: '正在同步课表…')
                  else ...[
                    Text('尚未同步课表', style: theme.textTheme.titleMedium),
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
    final schedule = _store.schedule;
    final exams = TimetableExams.watch(
      context,
      schedule?.semester ?? AcademicTerm.current(now),
    );
    final current = _displayWeek(now);
    final limit = TimetableExams.maxWeek(_store, exams);
    if (_week > limit || (_week == _lastCurrent && current != _lastCurrent)) {
      _week = current;
      _selectedDate = null;
      _selectedCourse = null;
    }
    _lastCurrent = current;
    final desktop = DesktopController.maybeOf(context);
    final agenda = schedule == null
        ? null
        : TodayAgenda(
            schedule: schedule,
            semesterStart:
                _store.semesterStart ?? SemesterCalendar.mondayOf(now),
            now: now,
          );
    final colors = Theme.of(context).colorScheme;
    final hasData =
        schedule != null || (exams?.exams.any((e) => e.start != null) ?? false);
    final first = _weekStart(now);
    final date = DateFormat('M月d日');
    final sync = _syncing
        ? SizedBox.square(
            dimension: 48,
            child: Center(
              child: MediaQuery.disableAnimationsOf(context)
                  ? const Icon(Icons.hourglass_top, semanticLabel: '正在同步课表')
                  : const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        semanticsLabel: '正在同步课表',
                      ),
                    ),
            ),
          )
        : IconButton(
            tooltip: '同步课表',
            onPressed: _sync,
            icon: const Icon(Icons.sync_rounded, size: 22),
          );
    final day = _selectedDate?.weekday ?? now.weekday;
    final tools = ScheduleTools(
      week: _showToday ? current : _week,
      day: _showToday ? now.weekday : day,
    );
    if (desktop != null) {
      return LayoutBuilder(
        builder: (context, bounds) {
          final panel = bounds.maxWidth >= 1000;
          final selected = panel ? _selectedCourse : null;
          final grid = !hasData
              ? SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: _emptySchedule(context),
                )
              : _WeekGrid(
                  key: _desktopGrid,
                  start: first,
                  week: _week,
                  selectedDate: _selectedDate,
                  selectedCourse: _selectedCourse,
                  slots: _slots,
                  courses: _weekCourses,
                  onOpen: (course) {
                    if (panel) {
                      setState(() => _selectedCourse = course);
                    } else {
                      _closeCourse();
                      _showCourse(course, _week);
                    }
                  },
                  now: now,
                );
          return _ScheduleFrame(
            header: _desktopToolbar(
              bounds.maxWidth,
              now,
              first,
              sync,
              tools,
              desktop.toggleMini,
            ),
            child: ClipRect(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  DesktopPane(
                    active: _showToday,
                    keepAlive: false,
                    child: _DayAgenda(
                      key: ValueKey(DateUtils.dateOnly(now)),
                      agenda: agenda,
                      active: widget.active && _showToday,
                      now: now,
                      empty: agenda == null ? _emptySchedule(context) : null,
                      onOpen: _showCourse,
                      onPower: widget.onPower,
                    ),
                  ),
                  DesktopPane(
                    active: !_showToday,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: DesktopReveal(
                            value: _week,
                            distance: 17,
                            child: grid,
                          ),
                        ),
                        if (panel)
                          SizedBox(
                            width: bounds.maxWidth >= 1350 ? 332 : 296,
                            child: Padding(
                              padding: const EdgeInsets.only(
                                right: 22,
                                bottom: 20,
                              ),
                              child: AnimatedSwitcher(
                                duration: desktopDuration(context, 215),
                                reverseDuration: desktopDuration(context, 125),
                                switchInCurve: Curves.easeOutCubic,
                                switchOutCurve: Curves.easeIn,
                                transitionBuilder: _detailTransition,
                                child: selected == null
                                    ? DesktopAgendaPanel(now: now)
                                    : Card(
                                        key: ObjectKey(selected),
                                        margin: EdgeInsets.zero,
                                        clipBehavior: Clip.antiAlias,
                                        child: _CourseDetails(
                                          course: selected,
                                          week: _week,
                                          onClose: _closeCourse,
                                        ),
                                      ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    }
    return SafeArea(
      bottom: false,
      child: _ScheduleFrame(
        header: _showToday
            ? _TodayHeader(
                now: now,
                agenda: agenda,
                active: widget.active,
                sync: sync,
                tools: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: '全局搜索',
                      icon: const Icon(Icons.search_rounded),
                      onPressed: () => showGlobalSearch(context),
                    ),
                    tools,
                  ],
                ),
              )
            : Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 14, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (hasData)
                          TextButton.icon(
                            onPressed: _pickWeek,
                            iconAlignment: IconAlignment.end,
                            icon: const Icon(
                              Icons.expand_more_rounded,
                              size: 24,
                            ),
                            label: Text('第 $_week 周'),
                            style: TextButton.styleFrom(
                              padding: EdgeInsets.zero,
                              textStyle: Theme.of(context)
                                  .textTheme
                                  .headlineSmall,
                              foregroundColor: colors.onSurface,
                            ),
                          )
                        else
                          Text(
                            '我的课表',
                            style: Theme.of(context).textTheme.headlineSmall,
                          ),
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (_store.canUndoScheduleEdit)
                              IconButton(
                                tooltip: '撤销上次修改',
                                onPressed: _undo,
                                icon: const Icon(Icons.undo_rounded),
                              ),
                            sync,
                            _HeaderAction(
                              child: IconButton(
                                tooltip: '添加课程',
                                icon: const Icon(Icons.add_rounded),
                                onPressed: () => openScheduleEditor(
                                  context,
                                  week: _week,
                                  day: day,
                                ),
                              ),
                            ),
                            _HeaderAction(child: tools),
                          ],
                        ),
                      ],
                    ),
                    if (hasData)
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Tooltip(
                            message: '按日期浏览',
                            child: TextButton(
                              onPressed: _pickDate,
                              style: TextButton.styleFrom(
                                padding: EdgeInsets.zero,
                                foregroundColor: colors.onSurfaceVariant,
                                textStyle: Theme.of(context)
                                    .textTheme
                                    .bodyMedium,
                              ),
                              child: Text(
                                '${date.format(first)} – ${date.format(first.add(const Duration(days: 6)))}',
                              ),
                            ),
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: '上一周',
                                onPressed: _week > 1
                                    ? () => _shiftWeek(-1)
                                    : null,
                                icon: const Icon(Icons.chevron_left_rounded),
                              ),
                              IconButton(
                                tooltip: '下一周',
                                onPressed: _week < _maxWeek
                                    ? () => _shiftWeek(1)
                                    : null,
                                icon: const Icon(Icons.chevron_right_rounded),
                              ),
                            ],
                          ),
                        ],
                      ),
                  ],
                ),
              ),
        child: _refreshable(
          IndexedStack(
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
              if (!hasData)
                SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(
                    20,
                    20,
                    20,
                    20 + MediaQuery.paddingOf(context).bottom,
                  ),
                  child: _emptySchedule(context),
                )
              else
                _WeekGrid(
                  start: first,
                  week: _week,
                  selectedDate: _selectedDate,
                  slots: _slots,
                  courses: _weekCourses,
                  onOpen: (course) => _showCourse(course, _week),
                  now: now,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

Widget _detailTransition(Widget child, Animation<double> animation) =>
    FadeTransition(
      opacity: animation,
      child: SlideTransition(
        position: Tween(
          begin: const Offset(.045, 0),
          end: Offset.zero,
        ).animate(animation),
        child: child,
      ),
    );

class _HeaderAction extends StatelessWidget {
  const _HeaderAction({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    alignment: Alignment.center,
    children: [
      CircleAvatar(
        radius: 19,
        backgroundColor: Theme.of(context).colorScheme.surfaceContainerLowest,
      ),
      child,
    ],
  );
}

class _ScheduleFrame extends StatelessWidget {
  const _ScheduleFrame({required this.header, required this.child});
  final Widget header;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: bounds.maxHeight * .48),
          child: SingleChildScrollView(
            key: ValueKey(header.runtimeType),
            primary: false,
            child: header,
          ),
        ),
        Expanded(child: child),
      ],
    ),
  );
}

const _days = ['一', '二', '三', '四', '五', '六', '日'];

// Keep a course's ink and paper colours consistent across both views and its sheet.
({Color paper, Color ink}) _courseColors(BuildContext context, Course course) =>
    scheduleCourseColors(
      course,
      dark: Theme.of(context).brightness == Brightness.dark,
    );
