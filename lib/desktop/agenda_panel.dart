import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/models/academic_term.dart';
import '../core/models/schedule_data.dart';
import '../core/ui/clocktower_art.dart';

import '../core/schedule/today_agenda.dart';
import '../core/storage/settings_store.dart';
import '../features/tasks/tasks.dart';
import 'desktop_controller.dart';
import 'desktop_motion.dart';
import '../features/schedule/schedule_screen.dart' show MiniWeekGrid;
import '../features/schedule/timetable_exams.dart';
import '../theme/app_theme.dart';
part 'mini_views.dart';

class DesktopAgendaPanel extends StatelessWidget {
  const DesktopAgendaPanel({super.key, required this.now});
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final balance = context.watch<SettingsStore>().balance;
    final theme = Theme.of(context);
    return ListView(
      primary: false,
      padding: EdgeInsets.zero,
      children: [
        ClipRRect(
          borderRadius: const BorderRadius.all(Radius.circular(16)),
          child: _LessonCard(now: now),
        ),
        _Timeline(now: now),
        const SizedBox(height: 14),
        TasksCard(now: now),
        const SizedBox(height: 22),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.bolt_rounded,
                      size: 20,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 6),
                    const Flexible(child: Text('宿舍电量')),
                  ],
                ),
                const SizedBox(height: 10),
                if (balance != null) ...[
                  Text(
                    '${balance.displayDegree} 度',
                    style: theme.textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 6),
                ],
                Text(
                  balance == null
                      ? '前往校园查询电量'
                      : '上次读取  ${DateFormat('MM-dd HH:mm').format(balance.fetchedAt)}',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class MiniSchedule extends StatelessWidget {
  const MiniSchedule({super.key});

  @override
  Widget build(BuildContext context) {
    final desktop = context.watch<DesktopController>();
    final theme = Theme.of(context);
    final custom = desktop.palette.isEmpty
        ? theme
        : theme.brightness == Brightness.dark
        ? AppTheme.dark(desktop.palette)
        : AppTheme.light(desktop.palette);
    return Theme(
      data: custom,
      child: Material(
        color: custom.colorScheme.surface,
        child: MediaQuery.withClampedTextScaling(
          minScaleFactor: desktop.scale,
          maxScaleFactor: desktop.scale,
          child: DesktopReveal(
            value: desktop.layout,
            vertical: true,
            distance: 6,
            child: ListenableBuilder(
              listenable: desktop.minute,
              builder: (context, _) => switch (desktop.layout) {
                MiniLayout.bar => _MiniBar(desktop.now()),
                MiniLayout.week => _MiniWeek(desktop.now()),
                MiniLayout.card => LayoutBuilder(
                  builder: (context, bounds) => SingleChildScrollView(
                    primary: false,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: bounds.maxHeight),
                      child: _LessonCard(now: desktop.now(), compact: true),
                    ),
                  ),
                ),
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _LessonCard extends StatelessWidget {
  const _LessonCard({required this.now, this.compact = false});
  final DateTime now;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final desktop = DesktopController.maybeOf(context)!;
    final store = context.watch<SettingsStore>();
    final data = store.schedule;
    final start = store.semesterStart;
    final agenda = data == null || start == null
        ? null
        : TodayAgenda(schedule: data, semesterStart: start, now: now);
    final today =
        agenda?.today.where((l) => l.status != LessonStatus.ended).toList() ??
        const <AgendaLesson>[];
    final focus = agenda?.focus ?? today.firstOrNull;
    final lesson = focus ?? agenda?.nextClass;
    final future = focus == null ? agenda?.nextClassDate : null;
    final course = lesson?.course;
    final active = lesson?.status == LessonStatus.active;
    final remaining = lesson?.minutesLeft;
    final title = future != null
        ? '${future.month} 月 ${future.day} 日 · 下一节'
        : remaining != null
        ? '距${active ? '下' : '上'}课 $remaining 分钟'
        : '今天';
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final primary = dark ? colors.onPrimaryContainer : colors.primary;
    final custom = compact && desktop.palette.isNotEmpty;
    final base = custom
        ? HSLColor.fromColor(colors.primary)
              .withLightness(dark ? .24 : .34)
              .toColor()
        : Color.lerp(const Color(0xff1c418f), primary, dark ? .15 : .65)!;
    final accent = custom
        ? HSLColor.fromColor(base).withLightness(dark ? .36 : .51).toColor()
        : Color.lerp(base, const Color(0xff608cf4), dark ? .26 : .72)!;
    final text = Theme.of(context).textTheme;
    void open(AgendaLesson target, DateTime date) {
      if (start != null) {
        desktop.openCourse(
          target.course,
          SemesterCalendar.weekForDate(date, start),
        );
      }
    }

    Widget button(String label, IconData icon, VoidCallback onTap) =>
        IconButton(
          tooltip: label,
          icon: Icon(icon, size: 17, color: Colors.white),
          onPressed: onTap,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: 32, height: 32),
          style: IconButton.styleFrom(
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        );
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [base, accent],
        ),
      ),
      child: Stack(
        children: [
          Positioned(
            right: compact ? -15 : -9,
            bottom: 0,
            width: compact ? 105 : 135,
            height: compact ? 96 : 116,
            child: const Opacity(opacity: .44, child: ClocktowerArt()),
          ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    base,
                    base.withValues(alpha: .65),
                    base.withValues(alpha: 0),
                  ],
                  stops: const [0, .48, 1],
                ),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              18,
              compact ? 7 : 14,
              12,
              compact ? 9 : 18,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onPanStart: compact ? (_) => desktop.drag() : null,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.schedule_rounded,
                                color: Color(0xffdceaff),
                                size: 16,
                              ),
                              const SizedBox(width: 7),
                              Flexible(
                                child: Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    color: Colors.white,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (compact)
                      const _MiniActions(light: true)
                    else
                      button(
                        '迷你课表',
                        Icons.picture_in_picture_alt_rounded,
                        desktop.toggleMini,
                      ),
                  ],
                ),
                SizedBox(height: compact ? 3 : 12),
                InkWell(
                  onTap: lesson == null
                      ? null
                      : () => open(lesson, future ?? now),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        course?.name ?? (data == null ? '尚未同步课表' : '暂无后续课程'),
                        style: text.titleLarge?.copyWith(
                          fontSize: compact ? 21 : 24,
                          color: Colors.white,
                        ),
                        maxLines: compact ? 1 : 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                      SizedBox(height: compact ? 4 : 9),
                      if (course != null)
                        Text(
                          [
                            course.timeRange.isEmpty
                                ? course.periodLabel
                                : course.timeRange.replaceAll('-', ' – '),
                            course.room,
                          ].where((s) => s.isNotEmpty).join('   ·   '),
                          maxLines: compact ? 1 : 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            color: Colors.white,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      if (active)
                        Padding(
                          padding: const EdgeInsets.only(top: 7, right: 68),
                          child: LinearProgressIndicator(
                            value: lesson?.progress,
                            color: Colors.white,
                            backgroundColor: Colors.white24,
                            borderRadius: BorderRadius.circular(5),
                          ),
                        ),
                      SizedBox(height: compact ? 8 : 20),
                      Text(
                        data == null
                            ? '在主窗口点击同步课表'
                            : today.isEmpty
                            ? '今天没有剩余课程'
                            : '今天还剩 ${today.length} 节课',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xffe6efff),
                        ),
                      ),
                    ],
                  ),
                ),
                if (compact && desktop.expanded) ...[
                  const Divider(height: 22, color: Colors.white30),
                  for (final item in today.where((item) => item != focus))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      textColor: Colors.white,
                      title: Text(item.course.name),
                      subtitle: Text(
                        '${item.course.timeRange}  ${item.course.room}',
                      ),
                      onTap: () => open(item, now),
                    ),
                  if (today.length < 2)
                    Text(
                      '今天没有其他课程',
                      style: text.bodyMedium?.copyWith(color: Colors.white),
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Timeline extends StatelessWidget {
  const _Timeline({required this.now});
  final DateTime now;
  @override
  Widget build(BuildContext context) {
    final desktop = DesktopController.maybeOf(context)!;
    final store = context.watch<SettingsStore>();
    final data = store.schedule, start = store.semesterStart;
    if (data == null || start == null) return const SizedBox.shrink();
    final agenda = TodayAgenda(schedule: data, semesterStart: start, now: now);
    final lessons = agenda.today
        .where((l) => l.status != LessonStatus.ended && l != agenda.focus)
        .toList();
    final tomorrow = lessons.isEmpty;
    final next = tomorrow ? agenda.tomorrow : lessons;
    final week = tomorrow ? agenda.tomorrowWeek : agenda.week;
    if (next.isEmpty || week == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tomorrow ? '明日安排' : '稍后课程', style: theme.textTheme.titleSmall),
          const SizedBox(height: 10),
          Card(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final lesson in next.take(3))
                  InkWell(
                    onTap: () => desktop.openCourse(lesson.course, week),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 13,
                      ),
                      child: Row(
                        children: [
                          Text(
                            lesson.time == null
                                ? lesson.course.periodLabel
                                : lesson.course.timeRange.split('-').first,
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: theme.colorScheme.primary,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Container(
                            color: theme.colorScheme.outlineVariant,
                            height: 30,
                            width: 1,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  lesson.course.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleSmall,
                                ),
                                if (lesson.course.room.isNotEmpty)
                                  Text(
                                    lesson.course.room,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodySmall,
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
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
