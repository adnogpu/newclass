import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/models/academic_term.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/exam_data.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/data/academic_service.dart';
import 'package:newclass/data/schedule_api.dart';
import 'package:newclass/features/academic/academic_page.dart';
import 'package:newclass/theme/app_theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

class _Academic extends AcademicService {
  _Academic(SettingsStore store) : super(store: store);

  final cache = <String, ExamData>{};
  final checks = <(String, bool)>[];
  final previews = <(String, int?)>[];
  Future<ExamData?> Function(String, AcademicCaptcha?)? onExam;
  Future<ScheduleData> Function(String, int?, AcademicCaptcha)? onSchedule;

  @override
  ExamData? cachedExams(String semester) => cache[semester];

  void publish(ExamData data) {
    cache[data.semester] = data;
    notifyListeners();
  }

  @override
  Future<ExamData?> queryExams(
    String semester, {
    AcademicCaptcha? captcha,
  }) async {
    checks.add((semester, captcha != null));
    return onExam?.call(semester, captcha);
  }

  @override
  Future<ScheduleData> querySchedule(
    String semester, {
    int? week,
    required AcademicCaptcha captcha,
  }) async {
    previews.add((semester, week));
    return onSchedule!(semester, week, captcha);
  }
}

ExamData _data(
  String semester,
  String name, {
  int minute = 8,
  String seat = '',
}) => ExamData(
  semester: semester,
  queriedAt: DateTime.utc(2026, 1, 31, 16, minute, 59),
  exams: [
    Exam(
      type: '期末',
      courseName: name,
      courseCode: 'MA101',
      teacher: '示例教师',
      campus: '主校区',
      examCampus: '北校区',
      session: '第一场',
      examTime: '',
      room: '教室 A101',
      seat: seat,
      admissionNo: 'TEST-12',
      note: '带好文具',
      start: DateTime.utc(2026, 2, 5, 0, 30),
      end: DateTime.utc(2026, 2, 5, 2),
    ),
  ],
);

ScheduleData _schedule(String semester, List<Course> courses) => ScheduleData(
  semester: semester,
  timeModeId: '',
  weekdays: ScheduleData.weekdayNames,
  slots: ScheduleSlot.fallback,
  courses: courses,
  notes: const [],
  fetchedAt: DateTime.utc(2026, 7, 1, 16, 45),
);

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  late SettingsStore store;
  late _Academic service;
  final current = AcademicTerm.current(DateTime.now());
  final previous = AcademicTerm.shift(current, -1);
  final next = AcademicTerm.shift(current, 1);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    store = SettingsStore(
      await SharedPreferences.getInstance(),
      FakeCredentialStore()..account = 'test-owner',
    );
    await store.load();
    service = _Academic(store);
  });

  Future<void> open(
    WidgetTester tester, {
    bool exams = true,
    bool narrow = false,
  }) async {
    await tester.binding.setSurfaceSize(
      narrow ? const Size(320, 760) : const Size(1240, 900),
    );
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: store),
          ChangeNotifierProvider<AcademicService>.value(value: service),
        ],
        child: MaterialApp(
          theme: narrow ? AppTheme.dark() : AppTheme.light(),
          home: AcademicPage(exams: exams),
        ),
      ),
    );
    await tester.pump();
  }

  Finder shortcut(String label) => find.widgetWithText(ChoiceChip, label);

  testWidgets('切换学年和上下学期不会被上个学期迟到的结果覆盖', (tester) async {
    final pending = Completer<ExamData?>();
    service.onExam = (_, _) => pending.future;
    await open(tester);
    final year = int.parse(current.substring(0, 4));
    final term = current.endsWith('1') ? 1 : 2;
    final target = '${year - 2}-${year - 1}-${3 - term}';
    await tester.tap(find.byKey(ValueKey('year-$year')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await _tap(tester, find.text('${year - 2}-${year - 1}').last);
    await _tap(tester, find.byKey(ValueKey('term-$term')));
    await _tap(tester, find.text(term == 1 ? '下学期' : '上学期').last);
    expect(service.checks, [(current, false)]);
    service.onExam = (semester, _) async => ExamData(
      semester: semester,
      queriedAt: DateTime.utc(2026, 1, 1),
      exams: const [
        Exam(type: '期初', courseName: '课程甲', examTime: '待学院通知'),
        Exam(type: '期中', courseName: '课程乙', examTime: '另行通知'),
      ],
    );
    await _tap(tester, find.text('查询考试'));
    expect(service.checks.last, (target, true));
    pending.complete(_data(current, '迟到的考试'));
    await tester.pumpAndSettle();
    expect(find.text('迟到的考试'), findsNothing);
    expect(find.text('期初'), findsOneWidget);
    expect(find.text('期中'), findsOneWidget);
    expect(find.text('待学院通知'), findsOneWidget);
    expect(find.text(AcademicTerm.label(target)), findsOneWidget);
  });

  testWidgets('先显示缓存，静默查询一次，日期按北京时间跨日到分钟，详情可展开', (tester) async {
    final pending = Completer<ExamData?>();
    service.cache[current] = _data(current, '缓存课程');
    service.onExam = (_, _) => pending.future;
    await open(tester, narrow: true);
    expect(service.checks, [(current, false)]);
    expect(find.text('缓存课程'), findsOneWidget);
    expect(find.text('2026-02-01 00:08'), findsOneWidget);
    expect(find.textContaining('每天自动查询本学期'), findsOneWidget);
    expect(find.textContaining('可能变动'), findsOneWidget);
    pending.complete(_data(current, '数学', minute: 9, seat: '17'));
    await tester.pumpAndSettle();
    expect(find.text('缓存课程'), findsNothing);
    expect(find.text('期末'), findsOneWidget);
    expect(find.text('2026-02-05 08:30–10:00'), findsOneWidget);
    expect(find.textContaining('北校区 · 教室 A101'), findsOneWidget);
    service.publish(_data(current, '数学', minute: 9));
    await tester.pumpAndSettle();
    expect(find.textContaining('座位号  17'), findsOneWidget);
    await _tap(tester, find.text('考试详情'));
    expect(find.textContaining('TEST-12'), findsOneWidget);
    expect(find.textContaining('带好文具'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('后台先完成时，稍后跳过的静默查询不会覆盖成功状态', (tester) async {
    final pending = Completer<ExamData?>();
    service.onExam = (_, _) => pending.future;
    await open(tester);
    service.publish(_data(current, '后台考试', minute: 10));
    pending.complete(null);
    await tester.pumpAndSettle();
    expect(find.textContaining('自动查询未完成'), findsNothing);
    expect(find.text('后台考试'), findsOneWidget);
  });

  testWidgets('静默跳过和请求故障保留旧结果，后台更新移除失败提示，错误不泄露原文', (tester) async {
    service.cache[current] = _data(current, '原考试');
    await open(tester);
    await tester.pumpAndSettle();
    expect(find.textContaining('自动查询未完成'), findsOneWidget);
    expect(find.text('原考试'), findsOneWidget);
    service.publish(_data(current, '更新的考试', minute: 10));
    await tester.pumpAndSettle();
    expect(find.textContaining('自动查询未完成'), findsNothing);
    for (final (error, hint) in [
      (const ScheduleMaintenanceException(), '维护'),
      (const ScheduleException('验证码 test-owner'), '验证码'),
      (const ScheduleSessionExpiredException('test-owner'), '登录已过期'),
      (const ScheduleException('test-owner: internal detail'), '查询失败'),
      (StateError('test-owner'), '查询失败'),
    ]) {
      service.onExam = (_, _) async => throw error;
      await _tap(tester, find.text('手动刷新'));
      expect(service.checks.last, (current, true));
      expect(find.textContaining(hint), findsOneWidget);
      expect(find.text('更新的考试'), findsOneWidget);
      expect(find.textContaining('test-owner'), findsNothing);
      expect(find.text('2026-02-01 00:10'), findsOneWidget);
    }
  });

  testWidgets('其它学期按需查询，区分无缓存和成功空结果，切换标签不重复静默查询', (tester) async {
    service.onExam = (_, _) async => throw const ScheduleMaintenanceException();
    await open(tester);
    await tester.pumpAndSettle();
    expect(find.text('暂无缓存'), findsOneWidget);
    await _tap(tester, shortcut('上学期'));
    expect(service.checks, [(current, false)]);
    expect(find.textContaining('维护'), findsNothing);
    service.onExam = (semester, _) async => ExamData(
      semester: semester,
      queriedAt: DateTime.utc(2026, 2, 1),
      exams: const [],
    );
    await _tap(tester, find.text('查询考试'));
    expect(service.checks.last, (previous, true));
    expect(find.textContaining('本次查询暂无'), findsOneWidget);
    expect(find.text('暂无缓存'), findsNothing);
    await _tap(tester, shortcut('下学期'));
    await _tap(tester, find.text('查询考试'));
    expect(service.checks.last, (next, true));
    await _tap(tester, shortcut('本学期'));
    await _tap(tester, find.text('学期课表'));
    await _tap(tester, find.text('考试安排'));
    expect(service.checks.length, 3);
  });

  const native = MethodChannel('newclass/native');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final challenge = CaptchaChallenge(
    uid: 'sample',
    imageBytes: base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    ),
  );

  testWidgets('Android 主动查询考试和学期课表使用已有本机识别，静默检查不弹窗', (tester) async {
    var reads = 0;
    messenger.setMockMethodCallHandler(native, (call) async {
      expect(call.method, 'ocrCaptcha');
      expect(call.arguments['bytes'], challenge.imageBytes);
      reads++;
      return ['3+5='];
    });
    addTearDown(() => messenger.setMockMethodCallHandler(native, null));
    await open(tester);
    await tester.pumpAndSettle();
    expect(reads, 0);
    service.onExam = (semester, ask) async {
      expect(await ask!(challenge, null), 8);
      return _data(semester, '自动识别后查询');
    };
    await _tap(tester, find.text('查询考试'));
    expect(find.text('自动识别后查询'), findsOneWidget);
    expect(find.text('验证码'), findsNothing);
    await _tap(tester, find.text('学期课表'));
    service.onSchedule = (semester, _, ask) async {
      expect(await ask(challenge, null), 8);
      return _schedule(semester, const []);
    };
    await _tap(tester, find.text('查询课表'));
    expect(reads, 2);
    expect(find.text('验证码'), findsNothing);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('本机未识别时原图交给用户，可取消并保留缓存', (tester) async {
    var reads = 0;
    messenger.setMockMethodCallHandler(native, (call) async {
      reads++;
      return [''];
    });
    addTearDown(() => messenger.setMockMethodCallHandler(native, null));
    service.cache[current] = _data(current, '保留的安排');
    await open(tester);
    await tester.pumpAndSettle();
    service.onExam = (_, ask) async {
      expect(await ask!(challenge, null), isNull);
      return null;
    };
    await tester.tap(find.text('手动刷新'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(reads, 1);
    expect(find.text('验证码'), findsOneWidget);
    await _tap(tester, find.byType(CloseButton));
    expect(find.text('保留的安排'), findsOneWidget);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('Android 识别期间切换学期，丢弃旧结果且不弹出旧验证码', (tester) async {
    final pending = Completer<List<String>>();
    var started = false;
    messenger.setMockMethodCallHandler(native, (call) async {
      started = true;
      return pending.future;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(native, null));
    await open(tester);
    await tester.pumpAndSettle();
    final returned = Completer<int?>();
    service.onExam = (_, ask) async {
      returned.complete(await ask!(challenge, null));
      return null;
    };
    await tester.tap(find.text('查询考试'));
    await tester.pump();
    expect(started, isTrue);
    await tester.tap(shortcut('上学期'));
    await tester.pump();
    pending.complete(['3+5=']);
    await tester.pumpAndSettle();
    expect(returned.isCompleted, isTrue);
    expect(await returned.future, isNull);
    expect(find.text('验证码'), findsNothing);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('主动查询显示验证码，取消不清空原结果或泄露提示', (tester) async {
    service.cache[current] = _data(current, '原考试');
    await open(tester);
    await tester.pumpAndSettle();
    service.onExam = (semester, captcha) async {
      final answer = await captcha!(challenge, 'test-owner');
      expect(answer, isNull);
      throw const LoginException('test-owner');
    };
    await tester.tap(find.text('手动刷新'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('验证码'), findsOneWidget);
    expect(find.textContaining('test-owner'), findsNothing);
    await _tap(tester, find.byType(CloseButton));
    expect(find.textContaining('已取消查询'), findsOneWidget);
    expect(find.text('原考试'), findsOneWidget);
  });

  testWidgets('切号隔离缓存和未完成请求，旧回调无法打开验证码', (tester) async {
    final pending = Completer<ExamData?>();
    service.cache[current] = _data(current, '前账号考试');
    await open(tester);
    await tester.pumpAndSettle();
    late AcademicCaptcha ask;
    service.onExam = (_, captcha) async {
      if (captcha == null) return null;
      ask = captcha;
      return pending.future;
    };
    await tester.tap(find.text('手动刷新'));
    await tester.pump();
    service.cache.clear();
    await store.updateAccount('mock-next');
    await tester.pump();
    final answer = await ask(
      CaptchaChallenge(uid: '', imageBytes: base64Decode('')),
      null,
    );
    expect(answer, isNull);
    pending.complete(_data(current, '迟到的考试'));
    await tester.pumpAndSettle();
    expect(find.text('前账号考试'), findsNothing);
    expect(find.text('迟到的考试'), findsNothing);
    expect(find.text('暂无缓存'), findsOneWidget);
  });

  testWidgets('课表接收考试缓存更新，并按当前及存档开学日期筛选北京时间周界', (tester) async {
    await store.saveSchedule(_schedule(previous, const []));
    await store.setSemesterStart(DateTime(2026, 1, 5));
    await store.saveSchedule(_schedule(current, const []));
    await store.setSemesterStart(DateTime(2026, 1, 12));
    service.onSchedule = (semester, _, _) async =>
        _schedule(semester, const []);
    await open(tester, exams: false);
    await tester.pumpAndSettle();
    await _tap(tester, find.byKey(const ValueKey('week-null')));
    await _tap(tester, find.text('第 2 周').last);
    await _tap(tester, find.text('查询课表'));
    expect(find.text('第 2 周考试'), findsNothing);
    final exams = [
      Exam(courseName: '前一周周日', start: DateTime.utc(2026, 1, 18, 15, 59)),
      Exam(courseName: '本周周一', start: DateTime.utc(2026, 1, 18, 16)),
      Exam(courseName: '下一周周一', start: DateTime.utc(2026, 1, 25, 16)),
      const Exam(courseName: '时间未定课程', examTime: '以学院通知为准'),
    ];
    service.publish(
      ExamData(
        semester: current,
        queriedAt: DateTime.utc(2026, 1, 6),
        exams: exams,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('第 2 周考试'), findsOneWidget);
    expect(find.text('前一周周日'), findsNothing);
    expect(find.text('本周周一'), findsOneWidget);
    expect(find.text('下一周周一'), findsNothing);
    expect(find.text('时间未定课程'), findsOneWidget);
    await _tap(tester, find.text('第 2 周考试'));
    expect(find.text('本周周一'), findsNothing);
    service.publish(
      ExamData(
        semester: previous,
        queriedAt: DateTime.utc(2026, 1, 6),
        exams: exams,
      ),
    );
    await _tap(tester, shortcut('上学期'));
    await _tap(tester, find.byKey(const ValueKey('week-null')));
    await _tap(tester, find.text('第 2 周').last);
    await _tap(tester, find.text('查询课表'));
    expect(find.text('前一周周日'), findsOneWidget);
    expect(find.text('本周周一'), findsNothing);
    expect(find.text('时间未定课程'), findsOneWidget);
    expect(service.checks, isEmpty);
  });

  testWidgets('课表未存档不猜测开学日，显示同学期全部考试并说明，查询失败保留结果', (tester) async {
    await store.saveSchedule(_schedule(current, const []));
    service.cache[current] = _data(current, '其他学期考试');
    service.cache[next] = _data(next, '目标学期考试', seat: '07');
    service.onSchedule = (semester, _, _) async =>
        _schedule(semester, const []);
    await open(tester, exams: false);
    await tester.pumpAndSettle();
    await _tap(tester, shortcut('下学期'));
    await _tap(tester, find.text('查询课表'));
    expect(find.text('全学期考试'), findsOneWidget);
    expect(find.text('目标学期考试'), findsOneWidget);
    expect(find.textContaining('无法按周筛选'), findsNothing);
    await _tap(tester, find.byKey(const ValueKey('week-null')));
    await _tap(tester, find.text('第 2 周').last);
    await _tap(tester, find.text('查询课表'));
    expect(find.text('其他学期考试'), findsNothing);
    expect(find.textContaining('无法按周筛选'), findsOneWidget);
    expect(find.text('目标学期考试'), findsOneWidget);
    expect(find.textContaining('座位号  07'), findsOneWidget);
    service.onSchedule = (_, _, _) async =>
        throw const ScheduleMaintenanceException();
    await _tap(tester, find.text('手动刷新'));
    expect(find.textContaining('仍显示上次查询结果'), findsOneWidget);
    expect(find.text('目标学期考试'), findsOneWidget);
    expect(service.checks, isEmpty);
  });

  testWidgets('课表默认全部周，保留同节课程和周日，指定周查询只读且切号清空', (tester) async {
    final original = _schedule(current, const []);
    await store.saveSchedule(original);
    final before = store.schedule;
    service.onSchedule = (semester, week, ask) async => _schedule(semester, [
      const Course(name: '周日课程', day: 7, sections: [5, 6], weeks: [3]),
      if (week == null) ...[
        const Course(
          name: '同节课程甲',
          day: 1,
          sections: [1, 2],
          teacher: '张老师',
          room: '教学楼 B206',
          weeks: [1, 2, 3, 26],
        ),
        const Course(name: '同节课程乙', day: 1, sections: [1, 2], weeks: [1]),
      ],
    ]);
    await open(tester, exams: false);
    await tester.pumpAndSettle();
    expect(service.checks, isEmpty);
    expect(service.previews, isEmpty);
    await _tap(tester, shortcut('下学期'));
    await _tap(tester, find.text('查询课表'));
    expect(service.previews.single, (next, null));
    expect(find.textContaining('只读预览'), findsOneWidget);
    expect(find.text('星期一'), findsOneWidget);
    expect(find.text('第1-2节'), findsNWidgets(2));
    expect(find.text('同节课程甲'), findsOneWidget);
    expect(find.text('同节课程乙'), findsOneWidget);
    expect(find.textContaining('张老师 · 教学楼 B206 · 第 1-3、26 周'), findsOneWidget);
    expect(find.text('星期日'), findsOneWidget);
    expect(find.text('周日课程'), findsOneWidget);
    expect(find.textContaining('2026-07-02 00:45'), findsOneWidget);
    await _tap(tester, find.byKey(const ValueKey('week-null')));
    await _tap(tester, find.text('第 3 周').last);
    expect(find.text('同节课程乙'), findsNothing);
    await _tap(tester, find.text('查询课表'));
    expect(service.previews.last, (next, 3));
    expect(find.text('周日课程'), findsOneWidget);
    expect(store.schedule, same(before));
    await store.updateAccount('mock-next');
    await tester.pumpAndSettle();
    expect(find.text('周日课程'), findsNothing);
    await _tap(tester, find.text('考试安排'));
    expect(service.checks, [(current, false)]);
  });
}
