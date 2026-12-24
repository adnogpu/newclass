class ExamData {
  const ExamData({
    required this.semester,
    required this.queriedAt,
    required this.exams,
  });

  final String semester;
  final DateTime queriedAt;
  final List<Exam> exams;

  Map<String, dynamic> toJson() => {
    'semester': semester,
    'queriedAt': queriedAt.toUtc().toIso8601String(),
    'exams': exams.map((exam) => exam.toJson()).toList(),
  };

  factory ExamData.fromJson(Map<String, dynamic> json) => ExamData(
    semester: json['semester'] as String,
    queriedAt: DateTime.parse(json['queriedAt'] as String).toUtc(),
    exams: (json['exams'] as List)
        .map((item) => Exam.fromJson(item as Map<String, dynamic>))
        .toList(growable: false),
  );
}

class Exam {
  const Exam({
    this.type = '',
    this.courseName = '',
    this.courseCode = '',
    this.teacher = '',
    this.campus = '',
    this.examCampus = '',
    this.session = '',
    this.examTime = '',
    this.room = '',
    this.seat = '',
    this.admissionNo = '',
    this.note = '',
    this._start,
    this._end,
  });

  final String type;
  final String courseName;
  final String courseCode;
  final String teacher;
  final String campus;
  final String examCampus;
  final String session;
  final String examTime;
  final String room;
  final String seat;
  final String admissionNo;
  final String note;
  final DateTime? _start;
  final DateTime? _end;

  DateTime? get start => _start ?? _parseTime()?.$1;
  DateTime? get end => _end ?? _parseTime()?.$2;

  static final _range = RegExp(
    r'(\d{4})-(\d{1,2})-(\d{1,2})\s+(\d{1,2}):(\d{2})\s*[~～–—-]\s*(\d{1,2}):(\d{2})',
  );

  // The portal prints Beijing wall time, regardless of the device's time zone.
  (DateTime, DateTime)? _parseTime() {
    final match = _range.firstMatch(examTime);
    if (match == null) return null;
    int part(int i) => int.parse(match[i]!);
    final date = DateTime.utc(part(1), part(2), part(3));
    if (date.month != part(2) ||
        date.day != part(3) ||
        part(4) > 23 ||
        part(5) > 59 ||
        part(6) > 23 ||
        part(7) > 59) {
      return null;
    }
    final start = date.add(Duration(hours: part(4) - 8, minutes: part(5)));
    final end = date.add(Duration(hours: part(6) - 8, minutes: part(7)));
    return end.isAfter(start) ? (start, end) : null;
  }

  Map<String, dynamic> toJson() => {
    'type': type,
    'courseName': courseName,
    'courseCode': courseCode,
    'teacher': teacher,
    'campus': campus,
    'examCampus': examCampus,
    'session': session,
    'examTime': examTime,
    'room': room,
    'seat': seat,
    'admissionNo': admissionNo,
    'note': note,
    'start': start?.toUtc().toIso8601String(),
    'end': end?.toUtc().toIso8601String(),
  };

  factory Exam.fromJson(Map<String, dynamic> json) => Exam(
    type: '${json['type'] ?? ''}',
    courseName: '${json['courseName'] ?? ''}',
    courseCode: '${json['courseCode'] ?? ''}',
    teacher: '${json['teacher'] ?? ''}',
    campus: '${json['campus'] ?? ''}',
    examCampus: '${json['examCampus'] ?? ''}',
    session: '${json['session'] ?? ''}',
    examTime: '${json['examTime'] ?? ''}',
    room: '${json['room'] ?? ''}',
    seat: '${json['seat'] ?? ''}',
    admissionNo: '${json['admissionNo'] ?? ''}',
    note: '${json['note'] ?? ''}',
    start: DateTime.tryParse('${json['start'] ?? ''}')?.toUtc(),
    end: DateTime.tryParse('${json['end'] ?? ''}')?.toUtc(),
  );
}
