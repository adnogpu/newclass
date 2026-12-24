part of 'academic_page.dart';

DateTime _beijing(DateTime instant) =>
    instant.toUtc().add(const Duration(hours: 8));

String _stamp(DateTime instant) =>
    DateFormat('yyyy-MM-dd HH:mm').format(_beijing(instant));

String _examTime(Exam exam) {
  final start = exam.start;
  final end = exam.end;
  if (start == null) return exam.examTime.isEmpty ? '考试时间待定' : exam.examTime;
  if (end == null) return _stamp(start);
  final sameDay = DateUtils.isSameDay(_beijing(start), _beijing(end));
  final until = sameDay
      ? DateFormat('HH:mm').format(_beijing(end))
      : _stamp(end);
  return '${_stamp(start)}–$until';
}

List<Widget> _examResults(ExamData? data, bool busy) {
  if (data == null) {
    return [
      if (busy)
        const LoadingPlaceholder(label: '正在查询考试安排')
      else
        const Text('该学期暂无考试缓存，请点击“查询考试”。'),
    ];
  }
  return [
    SectionLabel(
      text: AcademicTerm.label(data.semester),
      trailing: Text('共 ${data.exams.length} 场'),
    ),
    const SizedBox(height: 10),
    if (data.exams.isEmpty) const Text('本次查询暂无期初、期中或期末考试安排。'),
    ..._examCards(data.exams),
  ];
}

List<Widget> _examCards(List<Exam> exams) {
  final ordered = [...exams]
    ..sort((a, b) {
      final first = a.start;
      final second = b.start;
      if (first == null) return second == null ? a.type.compareTo(b.type) : 1;
      return second == null ? -1 : first.compareTo(second);
    });
  return [
    for (final (index, exam) in ordered.indexed)
      _ExamCard(key: ValueKey((index, exam)), exam: exam),
  ];
}

class _ExamCard extends StatelessWidget {
  const _ExamCard({super.key, required this.exam});

  final Exam exam;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final room = [
      exam.examCampus,
      exam.room,
    ].where((s) => s.isNotEmpty).join(' · ');
    final details = [
      ('课程代码', exam.courseCode),
      ('教师', exam.teacher),
      ('开课校区', exam.campus),
      ('考试校区', exam.examCampus),
      ('考试场次', exam.session),
      ('准考证号', exam.admissionNo),
      ('备注', exam.note),
    ];
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                StatusBadge(
                  label: exam.type.isEmpty ? '考试' : exam.type,
                  background: colors.primaryContainer,
                  foreground: colors.onPrimaryContainer,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    exam.courseName,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              _examTime(exam),
              style: theme.textTheme.titleMedium?.copyWith(
                color: colors.primary,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 18,
              runSpacing: 4,
              children: [
                Text('考场  ${room.isEmpty ? '待定' : room}'),
                Text(
                  '座位号  ${exam.seat.isEmpty ? '暂无，可手动刷新确认' : exam.seat}',
                  style: theme.textTheme.titleSmall,
                ),
              ],
            ),
            if (details.any((item) => item.$2.isNotEmpty))
              ExpansionTile(
                title: const Text('考试详情'),
                tilePadding: EdgeInsets.zero,
                expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (label, value) in details)
                    if (value.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text('$label  $value'),
                      ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

Widget _previewExams(ExamData data, int? week, SettingsStore store) {
  final start = store.schedule?.semester == data.semester
      ? store.semesterStart
      : store.scheduleArchives
            .where((a) => a.semester == data.semester)
            .firstOrNull
            ?.semesterStart;
  final knownWeek = week != null && start != null;
  final dated = <Exam>[];
  final pending = <Exam>[];
  if (knownWeek) {
    // The stored start is a calendar date. Compare Beijing wall dates without
    // converting local midnights through the device's time zone or DST rules.
    final monday = DateTime.utc(
      start.year,
      start.month,
      start.day + (week - 1) * 7 - start.weekday + 1,
    );
    final nextMonday = monday.add(const Duration(days: 7));
    for (final exam in data.exams) {
      final instant = exam.start;
      if (instant == null) {
        pending.add(exam);
      } else {
        final time = _beijing(instant);
        if (!time.isBefore(monday) && time.isBefore(nextMonday)) {
          dated.add(exam);
        }
      }
    }
  } else {
    dated.addAll(data.exams);
  }
  return ExpansionTile(
    key: ValueKey((data.semester, week)),
    initiallyExpanded: true,
    tilePadding: EdgeInsets.zero,
    expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
    title: Text(knownWeek ? '第 $week 周考试' : '全学期考试'),
    subtitle: Text('上次成功查询 ${_stamp(data.queriedAt)} · 北京时间'),
    children: [
      if (week != null && !knownWeek) const Text('没有该学期的开学日期，无法按周筛选，以下为全学期考试。'),
      if (dated.isEmpty) Text(knownWeek ? '本周暂无已确定时间的考试。' : '本学期暂无考试安排。'),
      ..._examCards(dated),
      if (pending.isNotEmpty) ...[
        const Text('以下考试时间未定，暂不能确定周次。'),
        ..._examCards(pending),
      ],
    ],
  );
}

List<Widget> _scheduleResults(
  ScheduleData? data,
  int? week,
  bool busy,
  ExamData? exams,
  SettingsStore store,
) {
  if (data == null) {
    return [
      if (busy)
        const LoadingPlaceholder(label: '正在查询学期课表')
      else
        const Text('选择学期和周次后，点击“查询课表”预览。'),
    ];
  }
  // Keep every returned row, including overlapping lessons and unknown periods.
  final courses = [...data.courses]
    ..sort((a, b) {
      final day = a.day.compareTo(b.day);
      return day != 0 ? day : a.startSection.compareTo(b.startSection);
    });
  return [
    SectionLabel(
      text: AcademicTerm.label(data.semester),
      trailing: Text(week == null ? '全部周' : '第 $week 周'),
    ),
    const SizedBox(height: 6),
    Text('查询于 ${_stamp(data.fetchedAt)} · 共 ${courses.length} 条课程安排'),
    if (exams != null && exams.semester == data.semester)
      _previewExams(exams, week, store),
    if (courses.isEmpty) const Text('所选时段暂无课程。'),
    for (final (i, course) in courses.indexed) ...[
      if (i == 0 || courses[i - 1].day != course.day)
        Padding(
          padding: const EdgeInsets.only(top: 16, bottom: 8),
          child: SectionLabel(
            text: course.day >= 1 && course.day <= 7
                ? ScheduleData.weekdayNames[course.day - 1]
                : '星期待定',
          ),
        ),
      _CourseCard(course: course, slots: data.slots),
    ],
    for (final note in data.notes)
      if (note.isNotEmpty) Text('备注  $note'),
  ];
}

String _range(List<int> values) {
  final sorted = values.toSet().toList()..sort();
  final parts = <String>[];
  for (var i = 0; i < sorted.length; i++) {
    final start = sorted[i];
    while (i + 1 < sorted.length && sorted[i + 1] == sorted[i] + 1) {
      i++;
    }
    parts.add(start == sorted[i] ? '$start' : '$start-${sorted[i]}');
  }
  return parts.join('、');
}

class _CourseCard extends StatelessWidget {
  const _CourseCard({required this.course, required this.slots});

  final Course course;
  final List<ScheduleSlot> slots;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final period = course.sections.isNotEmpty
        ? '第${_range(course.sections)}节'
        : [
            course.rawPeriod,
            course.timeLabel,
            '节次待定',
          ].firstWhere((s) => s.isNotEmpty);
    final time = course.timeRange.isNotEmpty
        ? course.timeRange
        : ScheduleSlot.rangeFor(slots, course.sections);
    final weeks = course.weeks.isNotEmpty
        ? '第 ${_range(course.weeks)} 周'
        : course.rawWeeks.isEmpty
        ? '每周'
        : course.rawWeeks;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                StatusBadge(
                  label: period,
                  background: colors.secondaryContainer,
                  foreground: colors.onSecondaryContainer,
                ),
                if (time.isNotEmpty) Text(time),
                if (course.flag == 'P')
                  Text('调课', style: TextStyle(color: colors.tertiary)),
              ],
            ),
            const SizedBox(height: 8),
            Text(course.name, style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              [
                course.teacher.isEmpty ? '教师待定' : course.teacher,
                course.room.isEmpty ? '地点待定' : course.room,
                weeks,
              ].join(' · '),
              style: TextStyle(color: colors.onSurfaceVariant),
            ),
            if (course.note.isNotEmpty) Text(course.note),
          ],
        ),
      ),
    );
  }
}
