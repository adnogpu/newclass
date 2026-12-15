import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../../core/models/course.dart';
import '../../core/models/schedule_data.dart';

/// A series may move or be renamed. Never match a new term by title alone.
class TaskCourse {
  const TaskCourse(this.semester, this.series, this.name);

  final String semester;
  final String series;
  final String name;

  static String _key(Course course) => sha256
      .convert(
        utf8.encode(
          course.editId.isNotEmpty
              ? course.editId
              : jsonEncode([
                  course.name,
                  course.day,
                  course.sections,
                  course.teacher,
                  course.weeks,
                  course.room,
                ]),
        ),
      )
      .toString();

  factory TaskCourse.link(ScheduleData schedule, Course course) =>
      TaskCourse(schedule.semester, _key(course), course.name);

  Course? resolve(ScheduleData? schedule) {
    if (schedule == null || semester != schedule.semester) return null;
    return schedule.courses
        .where((course) => _key(course) == series)
        .firstOrNull;
  }

  Map<String, String> toJson() => {
    'semester': semester,
    'series': series,
    'name': name,
  };

  factory TaskCourse.fromJson(Map<String, dynamic> json) => TaskCourse(
    json['semester'] as String,
    json['series'] as String,
    json['name'] as String,
  );
}

class TaskItem {
  TaskItem({
    String? id,
    required String title,
    required this.due,
    this.note = '',
    this.course,
    this.weekly = false,
    this.minutesBefore,
    this.completedAt,
    Iterable<String> images = const [],
  }) : id = id ?? _newId(),
       title = title.trim(),
       images = List.unmodifiable(images) {
    if (this.id.isEmpty ||
        this.title.isEmpty ||
        due.year < 1900 ||
        due.year > 9999 ||
        (weekly && done) ||
        (minutesBefore != null &&
            (minutesBefore! < 0 || minutesBefore! >= 7 * 1440))) {
      throw const FormatException('待办信息无效');
    }
  }

  static String _newId() {
    final random = Random.secure();
    return base64Url.encode(List.generate(18, (_) => random.nextInt(256)));
  }

  final String id;
  final String title;
  final String note;
  final TaskCourse? course;
  final DateTime due;
  final int? minutesBefore;
  final bool weekly;
  final DateTime? completedAt;
  final List<String> images;

  bool get done => completedAt != null;
  DateTime? get reminder => minutesBefore == null
      ? null
      : due.subtract(Duration(minutes: minutesBefore!));

  // The active series keeps its native ID. Each archived or missed occurrence
  // is independent, so reopening one cannot spawn another weekly series.
  TaskItem occurrence({DateTime? completed, bool missed = false}) => TaskItem(
    id: weekly ? null : id,
    title: title,
    note: note,
    course: course,
    due: due,
    minutesBefore: missed ? null : minutesBefore,
    images: images,
    completedAt: completed,
  );

  TaskItem nextWeek() => TaskItem(
    id: id,
    title: title,
    note: note,
    course: course,
    weekly: true,
    due: DateTime(
      due.year,
      due.month,
      due.day + 7,
      due.hour,
      due.minute,
      due.second,
      due.millisecond,
    ),
    minutesBefore: minutesBefore,
    images: images,
  );

  Map<String, dynamic> projection() => {
    'id': id,
    'title': title,
    'due': due.millisecondsSinceEpoch,
    'remind': reminder?.millisecondsSinceEpoch,
    'weekly': weekly,
  };

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'due': due.millisecondsSinceEpoch,
    'minutesBefore': minutesBefore,
    'weekly': weekly,
    'completedAt': completedAt?.millisecondsSinceEpoch,
    'note': note,
    'course': course?.toJson(),
    'images': images,
  };

  factory TaskItem.fromJson(Map<String, dynamic> json) => TaskItem(
    id: json['id'] as String,
    title: json['title'] as String,
    due: DateTime.fromMillisecondsSinceEpoch(json['due'] as int),
    minutesBefore: json['minutesBefore'] as int?,
    weekly: json['weekly'] as bool,
    completedAt: json['completedAt'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(json['completedAt'] as int),
    note: json['note'] as String,
    course: json['course'] == null
        ? null
        : TaskCourse.fromJson(json['course'] as Map<String, dynamic>),
    images: (json['images'] as List).cast<String>(),
  );
}
