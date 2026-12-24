import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/exam_data.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/models/electricity_balance.dart';
import 'package:newclass/core/models/room_ref.dart';
import 'package:newclass/core/widgets/widget_data.dart';

ScheduleData _schedule() => ScheduleData(
  semester: '2026-2027-1',
  timeModeId: 'MODE',
  weekdays: ScheduleData.weekdayNames,
  slots: const [
    ScheduleSlot(label: '1,2节', sections: [1, 2], timeRange: '08:00-09:40'),
    ScheduleSlot(label: '3,4节', sections: [3, 4], timeRange: '09:55-11:35'),
  ],
  courses: const [
    Course(
      name: '示例课程',
      day: 3,
      sections: [1, 2],
      weeks: [12],
      room: '2213',
      teacher: '示例老师',
      timeLabel: '1,2节',
      timeRange: '08:00-09:40',
    ),
    Course(
      name: '旧课程',
      day: 3,
      sections: [3, 4],
      weeks: [1],
      room: '1101',
      timeLabel: '3,4节',
    ),
  ],
  notes: const [],
  fetchedAt: DateTime(2026, 11, 25, 18, 12),
);

void main() {
  test('schedule widget exposes the full cache and current week', () {
    final data = ScheduleWidgetData.build(
      schedule: _schedule(),
      semesterStart: DateTime(2026, 9, 7),
      now: DateTime(2026, 11, 25, 10),
    );
    expect(data['state'], 'synced');
    expect(data['semester'], '2026-2027-1');
    expect(data['semesterStart'], '2026-09-07');
    expect(data['week'], 12);
    final courses = data['courses'] as List;
    expect(courses.length, 2);
    final first = courses.first as Map;
    expect(first['name'], '示例课程');
    expect(first['day'], 3);
    expect(first['time'], '1,2节');
    expect(first['section'], '1,2节');
    expect(first['startTime'], '08:00');
    expect(first['endTime'], '09:40');
    expect(first['weeks'], [12]);
  });

  test(
    'exam rows use Beijing time beyond teaching weeks and only public fields',
    () {
      final schedule = _schedule();
      final data = ScheduleWidgetData.build(
        schedule: schedule,
        semesterStart: DateTime(2026, 9, 7),
        now: DateTime.utc(2027, 1, 8),
        exams: ExamData(
          semester: schedule.semester,
          queriedAt: DateTime.utc(2027, 1, 7),
          exams: [
            const Exam(
              courseName: '高等数学',
              examTime: '2027-1-8 9:00-11:00',
              room: 'A301',
              seat: '037',
              teacher: '示例老师',
              admissionNo: 'private',
              note: 'private',
            ),
            Exam.fromJson({
              'courseName': '次日考试',
              'start': '2027-01-08T16:05:00Z',
              'end': '2027-01-08T18:15:00Z',
            }),
            const Exam(examTime: '待定'),
            const Exam(examTime: '2027-01-08 18:00-17:00'),
          ],
        ),
      );
      expect(data['exams'], [
        {
          'date': '2027-01-08',
          'start': '09:00',
          'end': '11:00',
          'name': '高等数学',
          'room': 'A301',
          'seat': '037',
        },
        {
          'date': '2027-01-09',
          'start': '00:05',
          'end': '02:15',
          'name': '次日考试',
          'room': '',
          'seat': '',
        },
      ]);
      expect(data['week'], greaterThan(schedule.maxWeek));
      expect(data['maxWeek'], schedule.maxWeek);
      expect(data['fetchedAt'], schedule.fetchedAt.millisecondsSinceEpoch);
      expect(data['courses'], hasLength(2));
    },
  );

  test('unsynced schedule widget has an explicit state', () {
    final data = ScheduleWidgetData.build(
      schedule: null,
      semesterStart: null,
      now: DateTime(2026, 11, 25),
    );
    expect(data, {'state': 'unsynced', 'exams': []});
  });

  test('electricity widget formats degree, room and time', () {
    const room = RoomRef(
      roomNo: '2620',
      sysid: 'S1',
      areaid: 'A1',
      districtid: 'D1',
      buildid: 'B2',
      floorid: 'F6',
      roomid: 'R2620',
      roomName: '2620室',
      buildName: '2号学生公寓',
      floorName: '6楼',
    );
    final data = ElectricityWidgetData.build(
      ElectricityBalance(
        degree: '77.52001953125',
        fetchedAt: DateTime(2026, 11, 25, 14, 32),
        room: room,
      ),
    );
    expect(data['state'], 'ok');
    expect(data['degree'], '77.52');
    expect(data['room'], '2号学生公寓 · 6楼 · 2620室');
    expect(data['build'], '2号学生公寓');
    expect(data['floor'], '6楼');
    expect(data['roomName'], '2620室');
    expect(data['updated'], '14:32');
  });

  test('electricity widget has an empty state', () {
    final data = ElectricityWidgetData.build(null);
    expect(data['state'], 'none');
    expect(data['degree'], '—');
  });
}
