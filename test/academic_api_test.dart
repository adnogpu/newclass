import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:newclass/core/models/academic_term.dart';
import 'package:newclass/core/models/exam_data.dart';
import 'package:newclass/data/cookie_session.dart';
import 'package:newclass/data/schedule_api.dart';

const _term = '2026-2027-1';
const _other = '2025-2026-2';
final _now = DateTime.utc(2026, 7, 31, 23, 30);

http.Response _html(String body, [int status = 200]) =>
    http.Response.bytes(utf8.encode(body), status);

ScheduleApi _api(
  http.Response Function(http.Request request) respond, {
  DateTime Function()? clock,
}) {
  final api = ScheduleApi(
    session: CookieSession(client: MockClient((r) async => respond(r))),
    clock: clock ?? () => _now,
  );
  addTearDown(api.close);
  return api;
}

String _schedule(String? term, {String? week}) =>
    '''
  ${term == null ? '' : '<select name="xnxq01id"><option value="$_other"></option><option selected value="$term"></option></select>'}
  <select name="kbjcmsid"><option value="default"></option><option selected value="test-mode"></option></select>
  ${week == null ? '' : '<select name="zc"><option selected value="$week"></option></select>'}
  <table id="kbtable"><tr><th>节次</th></tr>
    <tr><th>1,2节</th><td>
      <div class="kbcontent">虚构课程甲<font title="周次(节次)">1-24(周)[01-02节]</font></div>
      <div class="kbcontent">虚构课程乙<font title="周次(节次)">3(周)[01-02节]</font></div>
    </td></tr>
  </table>''';

String _exams(String rows) => '''
  <table id="dataList"><tr><th>课程名称</th><th>考试时间</th></tr>$rows</table>''';
final _empty = _exams('<tr><td colspan="2">未查询到数据！</td></tr>');
final _pending = _exams('<tr><td>虚构课程丙</td><td>待定</td></tr>');

void main() {
  test('uses Beijing midnight on February 1 and August 1', () {
    expect(
      AcademicTerm.current(DateTime.utc(2026, 1, 31, 15, 59)),
      '2025-2026-1',
    );
    expect(AcademicTerm.current(DateTime.utc(2026, 1, 31, 16)), _other);
    expect(AcademicTerm.current(DateTime.utc(2026, 7, 31, 15, 59)), _other);
    expect(
      AcademicTerm.current(DateTime.utc(2026, 7, 31, 16).toLocal()),
      _term,
    );
    expect(AcademicTerm.current(DateTime.utc(2027, 1, 20)), _term);
  });

  test('validates consecutive academic years and shifts across years', () {
    expect(AcademicTerm.valid(_term), isTrue);
    for (final value in ['', '2026-2028-1', '2026-2027-3', '$_term ']) {
      expect(AcademicTerm.valid(value), isFalse);
    }
    expect(AcademicTerm.shift(_term, -1), _other);
    expect(AcademicTerm.shift(_other, 1), _term);
    expect(AcademicTerm.shift(_term, 3), '2027-2028-2');
    expect(AcademicTerm.shift(_term, -3), '2024-2025-2');
    expect(AcademicTerm.label(_term), contains('上学期'));
    expect(AcademicTerm.label(_other), contains('下学期'));
  });

  test('rejects bad terms and out-of-range weeks before sending', () async {
    var calls = 0;
    final api = _api((_) {
      calls++;
      return _html('');
    });
    for (final query in [
      () => api.fetchExams('2026-2028-1'),
      () => api.fetchTermSchedule(''),
      () => api.fetchTermSchedule(_term, week: 0),
      () => api.fetchTermSchedule(_term, week: 54),
    ]) {
      await expectLater(query(), throwsA(isA<ScheduleException>()));
    }
    expect(calls, 0);
  });

  test('automatic GET corrects a stale portal semester by POST', () async {
    final requests = <http.Request>[];
    final api = _api((r) {
      requests.add(r);
      return _html(_schedule(r.method == 'GET' ? _other : _term));
    });
    final data = await api.fetchSchedule();
    expect(data.semester, _term);
    expect(data.fetchedAt, _now);
    expect(requests.map((r) => r.method), ['GET', 'POST']);
    expect(requests.first.url.path, '/jsxsd/xskb/xskb_list.do');
    expect(requests.last.url, requests.first.url);
    expect(requests.last.headers['referer'], requests.first.url.toString());
    expect(requests.last.bodyFields, {
      'jx0404id': '',
      'cj0701id': '',
      'zc': '',
      'xnxq01id': _term,
      'kbjcmsid': 'test-mode',
    });
  });

  test(
    'automatic GET accepts legacy tables, explicit term requires a match',
    () async {
      final methods = <String>[];
      String? term;
      final api = _api((r) {
        methods.add(r.method);
        return _html(_schedule(term));
      });
      expect((await api.fetchSchedule()).semester, isEmpty);
      expect(methods, ['GET']);
      term = _other;
      expect((await api.fetchTermSchedule(_other)).semester, _other);
      expect(methods, ['GET', 'GET']);
      await expectLater(api.fetchSchedule(), throwsA(isA<ScheduleException>()));
      term = null;
      await expectLater(
        api.fetchTermSchedule(_term),
        throwsA(isA<ScheduleException>()),
      );
    },
  );

  test(
    'posts the requested week and removes lessons from other weeks',
    () async {
      final posted = <String>[];
      final api = _api((r) {
        if (r.method == 'GET') return _html(_schedule(_term));
        final week = r.bodyFields['zc']!;
        posted.add(week);
        return _html(_schedule(_term, week: week == '1' ? null : week));
      });
      for (final week in [1, 24, 53]) {
        final data = await api.fetchTermSchedule(_term, week: week);
        expect(data.currentWeekHint, week);
        expect(data.courses.map((c) => c.name), week == 53 ? [] : ['虚构课程甲']);
      }
      expect(posted, ['1', '24', '53']);
    },
  );

  test('rejects mismatched and explicitly cleared week selections', () async {
    for (final wrong in ['2', '']) {
      final api = _api((_) => _html(_schedule(_term, week: wrong)));
      await expectLater(
        api.fetchTermSchedule(_term, week: 3),
        throwsA(isA<ScheduleException>()),
      );
    }
  });

  test(
    'all three exam requests use the requested term and map headers by name',
    () async {
      final requests = <http.Request>[];
      final api = _api((r) {
        requests.add(r);
        return _html(switch (r.bodyFields['xqlb']) {
          '1' => _pending,
          '2' => _exams(
            '<tr><td>虚构课程乙</td><td>2026-11-02 14:00-16:00</td></tr>',
          ),
          _ =>
            '''<input type="hidden" name="xnxqid" value="$_term">
          <table id="dataList"><tr><th>考试时间</th><th>课程名称</th><th>考场</th>
          <th>考试场次</th><th>课程编号</th><th>考场校区</th><th>授课教师</th>
          <th>校区</th><th>备注</th><th>座位号</th><th>准考证号</th><th>序号</th></tr>
          <tr><td>2026-11-02<br>07:30 ~ 09:00</td><td>虚构课程甲</td><td>模拟教室</td>
          <td>模拟场次</td><td>DEMO</td><td>乙区</td><td>模拟教师</td><td>甲区</td>
          <td>虚构备注</td><td>007</td><td>DEMO-01</td><td>1</td></tr></table>''',
        });
      });
      final data = await api.fetchExams(_term);
      expect(requests, hasLength(3));
      for (final (i, r) in requests.indexed) {
        expect(r.method, 'POST');
        expect(r.url.path, '/jsxsd/xsks/xsksap_list');
        expect(
          r.headers['referer'],
          '${ScheduleApi.jwBase}/jsxsd/xsks/xsksap_query',
        );
        expect(
          r.headers['content-type'],
          contains('application/x-www-form-urlencoded'),
        );
        expect(r.bodyFields, {
          'xqlb': '${i + 1}',
          'xqlbmc': ['期初', '期中', '期末'][i],
          'sxxnxq': '',
          'dqxnxq': '',
          'ckbz': '',
          'xnxqid': _term,
        });
      }
      expect(data.semester, _term);
      expect(data.queriedAt, _now);
      expect(data.exams.map((e) => e.type), ['期末', '期中', '期初']);
      expect(data.exams.last.start, isNull);
      expect(data.exams.last.end, isNull);
      expect(data.exams.last.seat, isEmpty);
      expect(data.exams.first.toJson(), {
        'type': '期末',
        'courseName': '虚构课程甲',
        'courseCode': 'DEMO',
        'teacher': '模拟教师',
        'campus': '甲区',
        'examCampus': '乙区',
        'session': '模拟场次',
        'examTime': '2026-11-02 07:30 ~ 09:00',
        'room': '模拟教室',
        'seat': '007',
        'admissionNo': 'DEMO-01',
        'note': '虚构备注',
        'start': '2026-11-01T23:30:00.000Z',
        'end': '2026-11-02T01:00:00.000Z',
      });
      final decoded = ExamData.fromJson(jsonDecode(jsonEncode(data)));
      expect(decoded.toJson(), data.toJson());
      expect(decoded.exams.first.start, DateTime.utc(2026, 11, 1, 23, 30));
    },
  );

  test('exam timestamps are optional and invalid dates never roll forward', () {
    expect(const Exam().type, isEmpty);
    expect(const Exam(examTime: '2026-02-29 14:00~16:00').start, isNull);
    expect(const Exam(examTime: '2026-10-01 24:00~26:30').end, isNull);
    final exam = Exam(start: _now, end: _now.add(const Duration(hours: 1)));
    expect(Exam.fromJson(exam.toJson()).start, _now);
  });

  test(
    'returns an empty list only after all three successful queries',
    () async {
      var calls = 0;
      final api = _api((_) {
        calls++;
        return _html(_empty);
      });
      expect((await api.fetchExams(_term)).exams, isEmpty);
      expect(calls, 3);
    },
  );

  test('a timetable error row cannot be mistaken for an empty term', () async {
    final api = _api(
      (r) => _html(
        r.method == 'GET'
            ? _schedule(_other)
            : '''
      <input name="xnxq01id" value="$_term">
      <table id="kbtable"><tr><td>查询失败</td></tr></table>''',
      ),
    );
    await expectLater(
      api.fetchTermSchedule(_term),
      throwsA(isA<ScheduleException>()),
    );
  });

  test('a damaged or mismatched stage invalidates the complete result', () async {
    for (final invalid in [
      '<p>页面异常</p>',
      '<table id="dataList"><tr><th>未知列</th></tr></table>',
      _exams('<tr><td>查询失败</td></tr>'),
      _exams(
        '<tr><td colspan="2">无数据</td></tr><tr><td>虚构课程</td><td>待定</td></tr>',
      ),
      _exams('<tr><td></td><td>待定</td></tr>'),
      '<input name="xnxqid" value="$_other">$_empty',
      '<select name="xqlb"><option selected value="1"></option></select>$_empty',
    ]) {
      final api = _api(
        (r) => _html(r.bodyFields['xqlb'] == '3' ? invalid : _pending),
      );
      await expectLater(
        api.fetchExams(_term),
        throwsA(isA<ScheduleException>()),
      );
    }
  });

  test(
    'classifies maintenance, expired sessions and network errors on POST',
    () async {
      for (final (reply, error) in [
        (() => _html('教务维护'), isA<ScheduleMaintenanceException>()),
        (() => _html('', 503), isA<ScheduleMaintenanceException>()),
        (() => _html('', 403), isA<ScheduleSessionExpiredException>()),
        (() => _html('请重新登录'), isA<ScheduleSessionExpiredException>()),
        (
          () => _html(_exams('<tr><td>登录状态已失效</td></tr>')),
          isA<ScheduleSessionExpiredException>(),
        ),
        (
          () => throw TimeoutException('timeout'),
          isA<ScheduleNetworkException>(),
        ),
      ]) {
        final api = _api((r) {
          if (r.method == 'GET') return _html(_schedule(_other));
          if (r.bodyFields['xqlb'] == '1') return _html(_pending);
          return reply();
        });
        await expectLater(api.fetchTermSchedule(_term), throwsA(error));
        await expectLater(api.fetchExams(_term), throwsA(error));
      }
    },
  );

  test('rechecks the nightly pause between requests', () async {
    var now = _now;
    var calls = 0;
    final api = _api((_) {
      calls++;
      now = DateTime.utc(2026, 8, 1, 13);
      return _html(_empty);
    }, clock: () => now);
    await expectLater(
      api.fetchExams(_term),
      throwsA(isA<SchedulePausedException>()),
    );
    expect(calls, 1);
  });
}
