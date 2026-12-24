import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/models/academic_term.dart';
import '../../core/models/exam_data.dart';
import '../../core/models/schedule_data.dart';
import '../../core/storage/settings_store.dart';
import '../../data/academic_service.dart';

DateTime _beijing(DateTime instant) =>
    instant.toUtc().add(const Duration(hours: 8));

// Date-only coordinates avoid daylight-saving offsets on devices outside China.
DateTime _day(DateTime date) => DateTime.utc(date.year, date.month, date.day);

String _time(Exam exam) {
  final start = exam.start, end = exam.end;
  if (start == null) return exam.examTime;
  final clock = DateFormat('HH:mm');
  return [
    clock.format(_beijing(start)),
    if (end != null) clock.format(_beijing(end)),
  ].join('–');
}

String _place(Exam exam) => [
  if (exam.room.isNotEmpty) exam.room else '考场待定',
  if (exam.seat.isNotEmpty) '${exam.seat} 号座',
].join(' · ');

/// Exams stay separate from editable lessons, exports and course statistics.
class TimetableExams {
  TimetableExams(this.data, DateTime first, {int days = 7}) {
    final start = _day(first);
    for (final exam in data?.exams ?? const <Exam>[]) {
      final instant = exam.start;
      if (instant == null) continue;
      final date = _day(_beijing(instant));
      final offset = date.difference(start).inDays;
      if (offset < 0 || offset >= days) continue;
      byDay.putIfAbsent(date.weekday, () => []).add(exam);
    }
  }

  final ExamData? data;
  final byDay = <int, List<Exam>>{};
  bool get isEmpty => byDay.isEmpty;
  bool get hasWeekend => byDay.containsKey(6) || byDay.containsKey(7);
  List<Exam> get all => byDay.values.expand((items) => items).toList();
  String get stamp =>
      DateFormat('yyyy-MM-dd HH:mm').format(_beijing(data!.queriedAt));

  static TimetableExams today(BuildContext context, DateTime now) =>
      TimetableExams(
        watch(context, AcademicTerm.current(now)),
        _beijing(now),
        days: 1,
      );

  static ExamData? watch(BuildContext context, String? semester) {
    final service = context.watch<AcademicService?>();
    if (semester == null || service == null || !AcademicTerm.valid(semester)) {
      return null;
    }
    final data = service.cachedExams(semester);
    return data?.semester == semester ? data : null;
  }

  static Set<int> weeks(SettingsStore store, ExamData? data) {
    if (data == null ||
        (store.schedule != null && data.semester != store.schedule?.semester)) {
      return const {};
    }
    final start =
        store.semesterStart ?? SemesterCalendar.defaultStart(data.semester);
    final monday = _day(start).subtract(Duration(days: start.weekday - 1));
    final result = <int>{};
    for (final exam in data.exams) {
      if (exam.start case final time?) {
        final days = _day(_beijing(time)).difference(monday).inDays;
        if (days >= 0 && days < 53 * 7) result.add(days ~/ 7 + 1);
      }
    }
    return result;
  }

  static int maxWeek(SettingsStore store, ExamData? data) => weeks(
    store,
    data,
  ).fold(store.maxWeek, (max, week) => week > max ? week : max);

  void open(BuildContext context, {int? weekday}) {
    final term = data!.semester;
    final revision = context.read<SettingsStore>().revision;
    final selected = weekday == null ? all : byDay[weekday]!;
    showDialog<void>(
      context: context,
      builder: (context) {
        final store = context.watch<SettingsStore>();
        final latest = watch(context, term);
        final valid =
            store.revision == revision && latest?.queriedAt == data!.queriedAt;
        return AlertDialog(
          scrollable: true,
          title: Text(weekday == null ? '本周考试' : '考试安排'),
          content: SizedBox(
            width: 410,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: valid
                  ? [
                      Text(
                        '上次查询 $stamp（北京时间）',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      for (final exam in selected) ...[
                        const Divider(height: 26),
                        Text(
                          '${exam.type}考试 · ${exam.courseName}',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '${DateFormat('M月d日').format(_beijing(exam.start!))}  ${_time(exam)}',
                        ),
                        Text(
                          [
                            exam.examCampus,
                            _place(exam),
                          ].where((v) => v.isNotEmpty).join(' · '),
                        ),
                        if (exam.note.isNotEmpty) Text(exam.note),
                      ],
                      const SizedBox(height: 14),
                      const Text('考试安排可能变动，请以学校最新通知为准。'),
                    ]
                  : [const Text('账号或考试安排已更新，请关闭后重新查看。')],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('关闭'),
            ),
          ],
        );
      },
    );
  }

  Widget cell(BuildContext context, int weekday, double height) {
    final items = byDay[weekday];
    if (items == null) return SizedBox(height: height);
    final first = items.first;
    final colors = Theme.of(context).colorScheme;
    final start = DateFormat('HH:mm').format(_beijing(first.start!));
    return SizedBox(
      height: height,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(2, 1, 2, 4),
        child: Material(
          color: colors.errorContainer,
          borderRadius: BorderRadius.circular(9),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey('exam-day-$weekday'),
            onTap: () => open(context, weekday: weekday),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: Center(
                child: DefaultTextStyle(
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: colors.onErrorContainer,
                    fontSize: 11,
                    height: 1.25,
                    fontWeight: FontWeight.w600,
                  ),
                  child: LayoutBuilder(
                    builder: (context, constraints) => FittedBox(
                      fit: BoxFit.scaleDown,
                      child: SizedBox(
                        width: constraints.maxWidth,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                items.length == 1
                                    ? '考试 $start'
                                    : '${items.length} 场考试',
                              ),
                            ),
                            Text(first.courseName),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                items.length == 1 ? _place(first) : '查看全部',
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class TodayExams extends StatelessWidget {
  const TodayExams({super.key, required this.exams});
  final TimetableExams exams;

  @override
  Widget build(BuildContext context) {
    if (exams.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      key: const ValueKey('today-exams'),
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        color: colors.errorContainer,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => exams.open(context, weekday: exams.byDay.keys.first),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '今日考试 · ${exams.all.length} 场',
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: colors.onErrorContainer,
                  ),
                ),
                for (final exam in exams.all) ...[
                  const SizedBox(height: 8),
                  Text(
                    '${_time(exam)}  ${exam.courseName}',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: colors.onErrorContainer,
                    ),
                  ),
                  Text(
                    _place(exam),
                    style: TextStyle(color: colors.onErrorContainer),
                  ),
                ],
                const SizedBox(height: 8),
                Text(
                  '上次查询 ${exams.stamp}（北京时间）',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onErrorContainer,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
