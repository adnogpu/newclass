import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/models/course.dart';
import '../../core/models/schedule_data.dart';

const courseSwatches = [
  (0xFFDFE9FF, 0xFF2548A0, 0xFF233762, 0xFFCEE0FF),
  (0xFFDAF0E7, 0xFF125E4D, 0xFF173E37, 0xFFB0EDDA),
  (0xFFFFE5D4, 0xFF933E18, 0xFF513123, 0xFFFFD1AE),
  (0xFFEAE3FC, 0xFF594499, 0xFF3A2F58, 0xFFE0D1FF),
  (0xFFFFE1E9, 0xFF8F3553, 0xFF502C3E, 0xFFFFCADB),
  (0xFFFAEDBC, 0xFF765414, 0xFF483E22, 0xFFFFE59F),
];

({Color paper, Color ink}) scheduleCourseColors(
  Course course, {
  required bool dark,
}) {
  final custom = course.colorValue;
  if (custom != null && !courseSwatches.any((s) => s.$2 == custom)) {
    final tone = HSLColor.fromColor(Color(custom))
        .withAlpha(1)
        .withSaturation(.62);
    return (
      paper: tone.withLightness(dark ? .21 : .92).toColor(),
      ink: tone.withLightness(dark ? .85 : .25).toColor(),
    );
  }
  final s =
      courseSwatches.where((s) => s.$2 == course.colorValue).firstOrNull ??
      courseSwatches[course.name.hashCode % courseSwatches.length];
  return (paper: Color(dark ? s.$3 : s.$1), ink: Color(dark ? s.$4 : s.$2));
}

/// Keep the length and gaps of the original meeting. Never silently shorten
/// a multi-period course when the target is near the bottom of the grid.
Course? dragScheduleCourse(
  Course course, {
  required int week,
  required int day,
  required int row,
  required List<ScheduleSlot> slots,
}) {
  if (row < 0 ||
      row >= slots.length ||
      slots[row].sections.isEmpty ||
      course.sections.isEmpty ||
      day < 1 ||
      day > 7 ||
      week < 1) {
    return null;
  }
  final source = _slotIndexFor(course.startSection, slots);
  final offset = slots[source].sections.indexOf(course.startSection);
  final target = slots[row].sections;
  final delta =
      target[offset.clamp(0, target.length - 1)] - course.startSection;
  final sections = [for (final section in course.sections) section + delta];
  final valid = slots.expand((s) => s.sections).toSet();
  if (!sections.every(valid.contains)) return null;
  final moved = course.copyWith(day: day, weeks: [week], sections: sections);
  return moved.copyWith(
    timeLabel: moved.periodLabel,
    timeRange: delta == 0
        ? course.timeRange
        : ScheduleSlot.rangeFor(slots, sections),
  );
}

class _CourseEntry {
  const _CourseEntry(this.course, this.start, this.end);

  final Course course;
  final int start;
  final int end;
}

class PlacedCourse {
  const PlacedCourse({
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

List<PlacedCourse> layoutScheduleDay(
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

  final result = <PlacedCourse>[];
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
        PlacedCourse(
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
