import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/exam_data.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/core/widgets/widget_data.dart';
import 'package:newclass/data/academic_service.dart';
import 'package:newclass/data/cookie_session.dart';
import 'package:newclass/data/exam_refresh.dart';
import 'package:newclass/data/schedule_api.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

const _term = '2026-2027-1';
const _other = '2026-2027-2';
const _cookies = '{"jwgl.nustti.edu.cn":{"session":"fictional-cookie"}}';

ScheduleData _schedule(String semester) => ScheduleData(
  semester: semester,
  timeModeId: 'demo',
  weekdays: ScheduleData.weekdayNames,
  slots: ScheduleSlot.fallback,
  courses: const [],
  notes: const [],
  fetchedAt: DateTime.utc(2026, 9),
);

class _Portal {
  DateTime now = DateTime.utc(2026, 12, 1, 22); // Beijing 06:00 on Dec 2
  int requests = 0;
  int challenges = 0;
  int closed = 0;
  final logins = <(String, String, String, String)>[];
  final previews = <(String, int?)>[];
  Future<void> Function()? onFetch;
  ScheduleException? loginError;
  String? returnedTerm;
  bool empty = false;

  AcademicService service(SettingsStore store) => AcademicService(
    store: store,
    clock: () => now,
    apiFactory: () => _Api(this),
  );
}

class _Api extends ScheduleApi {
  _Api(this.portal)
    : super(
        session: CookieSession(
          client: MockClient((_) async => fail('Unexpected HTTP')),
        ),
      );

  final _Portal portal;

  @override
  Future<CaptchaChallenge> fetchCaptcha() async => CaptchaChallenge(
    uid: 'image-${++portal.challenges}',
    imageBytes: Uint8List(1),
  );

  @override
  Future<void> login({
    required String username,
    required String password,
    required String captchaUid,
    required String answer,
  }) async {
    portal.logins.add((username, password, captchaUid, answer));
    if (portal.loginError != null) throw portal.loginError!;
    importCookiesJson(_cookies);
  }

  @override
  Future<ExamData> fetchExams(String semester) async {
    portal.requests++;
    await portal.onFetch?.call();
    return ExamData(
      semester: portal.returnedTerm ?? semester,
      queriedAt: portal.now,
      exams: portal.empty
          ? const []
          : [
              Exam(
                courseName: '示例课程 ${portal.requests}',
                examTime: '2026-12-12 09:00-11:00',
                room: '示例考场',
                teacher: 'fictional-teacher',
                admissionNo: 'fictional-admission',
                seat: 'fictional-seat',
                note: 'fictional-note',
              ),
            ],
    );
  }

  @override
  Future<ScheduleData> fetchTermSchedule(String semester, {int? week}) async {
    portal.previews.add((semester, week));
    return _schedule(portal.returnedTerm ?? semester);
  }

  @override
  void close() {
    portal.closed++;
    super.close();
  }
}

Future<int?> _unused(CaptchaChallenge _, String? notice) async =>
    fail('Unexpected captcha');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  late FakeCredentialStore credentials;
  late SettingsStore store;
  late _Portal portal;
  late AcademicService service;

  Future<SettingsStore> load() async {
    final settings = SettingsStore(prefs, credentials);
    await settings.load();
    return settings;
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    credentials = FakeCredentialStore()
      ..account = 'fictional-student'
      ..password = 'fictional-password'
      ..cookies = _cookies;
    store = await load();
    portal = _Portal();
    service = portal.service(store);
  });

  test(
    'widget follows committed exams, edits, undo, semester and account',
    () async {
      const channel = MethodChannel('newclass/iosWidgets');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final snapshots = <Map<String, dynamic>>[];
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        messenger.setMockMethodCallHandler(channel, null);
      });
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = call.arguments as Map;
        if (args['key'] == WidgetPublisher.scheduleKey) {
          snapshots.add(
            jsonDecode(args['data'] as String) as Map<String, dynamic>,
          );
        }
        return null;
      });
      final publisher = WidgetPublisher();
      final foreground = SettingsStore(prefs, credentials, widgets: publisher);
      final worker = SettingsStore(prefs, credentials, widgets: publisher);
      await foreground.load();
      await worker.load();
      final manual = portal.service(foreground);
      final background = portal.service(worker);
      String name() =>
          (snapshots.last['exams'] as List).single['name'] as String;

      await refreshDailyExams(background, clock: () => portal.now);
      expect(snapshots.single['state'], 'synced');
      expect(snapshots.single['courses'], isEmpty);
      expect(snapshots.single['semester'], _term);
      expect(name(), '示例课程 1');
      expect(foreground.hasSchedule, isFalse);
      expect(prefs.containsKey(SettingsStore.scheduleKey), isFalse);

      await foreground.saveSchedule(_schedule(_term));
      await foreground.saveEdits(
        foreground.edits.add(
          const Course(name: '示例自定义课', day: 1, sections: [1, 2], weeks: [1]),
        ),
      );
      expect(name(), '示例课程 1');
      portal.now = portal.now.add(const Duration(days: 1));
      await refreshDailyExams(background, clock: () => portal.now);
      expect(name(), '示例课程 2');
      expect(snapshots.last['courses'], hasLength(1));
      await foreground.undoScheduleEdit();
      expect(snapshots.last['courses'], isEmpty);
      expect(name(), '示例课程 2');

      final published = snapshots.length;
      await manual.queryExams(_other, captcha: _unused);
      expect(snapshots, hasLength(published));
      await foreground.saveSchedule(_schedule(_other));
      expect(name(), '示例课程 3');
      await foreground.saveSchedule(_schedule(_term));
      expect(name(), '示例课程 2');
      await manual.queryExams(_term, captcha: _unused);
      expect(name(), '示例课程 4');
      portal.empty = true;
      await manual.queryExams(_term, captcha: _unused);
      expect(snapshots.last['exams'], isEmpty);
      expect(snapshots.last['state'], 'synced');
      portal.empty = false;
      await manual.queryExams(_term, captcha: _unused);
      await foreground.reloadCaches(publish: true);
      expect(name(), '示例课程 6');
      final beforeFailure = snapshots.length;
      portal.onFetch = () async => throw TimeoutException('fixture');
      await expectLater(
        manual.queryExams(_term, captcha: _unused),
        throwsA(isA<ScheduleNetworkException>()),
      );
      expect(snapshots, hasLength(beforeFailure));
      portal.onFetch = () => foreground.updateAccount('fictional-switch');
      await expectLater(
        background.queryExams(_term, captcha: _unused),
        throwsA(isA<ScheduleException>()),
      );
      expect(snapshots, hasLength(beforeFailure + 1));
      expect(snapshots.last, {'state': 'unsynced', 'exams': []});
      expect(portal.requests, 8);
    },
  );

  test(
    'Beijing days deduplicate across workers and terms including empty results',
    () async {
      final worker = portal.service(await load());
      portal.empty = true;
      expect((await service.queryExams(_term))!.exams, isEmpty);
      portal.now = DateTime.utc(2026, 12, 2, 12, 59);
      expect((await worker.queryExams(_term))!.exams, isEmpty);
      expect(portal.requests, 1);
      await worker.queryExams(_other);
      expect(portal.requests, 2);
      portal.now = DateTime.utc(2026, 12, 2, 22);
      await service.queryExams(_other);
      expect(portal.requests, 3);
      expect(store.scheduleAutoSyncAttempt, isNull);
    },
  );

  test('shared lease excludes background and schedule races without spending an attempt', () async {
    final worker = portal.service(await load());
    final started = Completer<void>();
    final finish = Completer<void>();
    portal.onFetch = () {
      started.complete();
      return finish.future;
    };
    final first = service.queryExams(_term);
    await started.future;
    expect(await worker.queryExams(_term), isNull);
    expect(await worker.queryExams(_other), isNull);
    await expectLater(
      worker.querySchedule(_other, captcha: _unused),
      throwsA(isA<ScheduleBusyException>()),
    );
    finish.complete();
    await first;
    portal.onFetch = null;
    expect((await worker.queryExams(_term))!.semester, _term);
    await worker.queryExams(_other);
    expect(portal.requests, 2);
  });

  test('no usable cookies skips silently and a later successful session can run today', () async {
    for (final raw in [null, '', 'bad', '{}']) {
      credentials.cookies = raw;
      expect(await service.queryExams(_term), isNull);
    }
    expect(portal.requests, 0);
    expect(portal.challenges, 0);
    expect(portal.logins, isEmpty);
    credentials.cookies = _cookies;
    await service.queryExams(_term);
    expect(portal.requests, 1);
  });

  test('failed daily fetch retains the previous timestamp, throttles retries and permits manual refresh', () async {
    final first = await service.queryExams(_term);
    portal.now = portal.now.add(const Duration(days: 1));
    portal.onFetch = () async => throw TimeoutException('fictional-detail');
    await expectLater(
      service.queryExams(_term),
      throwsA(isA<ScheduleNetworkException>()),
    );
    final worker = portal.service(await load());
    expect(await worker.queryExams(_term), isNull);
    expect(worker.cachedExams(_term)!.queriedAt, first!.queriedAt);
    expect(worker.cachedExams(_term)!.exams.single.courseName, '示例课程 1');
    expect(portal.requests, 2);
    portal.onFetch = null;
    await worker.queryExams(_term, captcha: _unused);
    expect((await service.queryExams(_term))!.queriedAt, portal.now);
    expect(portal.requests, 3);
    expect(portal.closed, 3);
  });

  test('manual captcha retries only on rejection and saves only a verified session', () async {
    credentials.cookies = null;
    final notices = <String?>[];
    final live = await service.queryExams(
      _term,
      captcha: (challenge, notice) async {
        notices.add(notice);
        portal.loginError = notices.length == 1
            ? const CaptchaRejectedException()
            : null;
        return notices.length;
      },
    );
    expect(notices, [null, '验证码错误，请重试']);
    expect(portal.logins, [
      ('fictional-student', 'fictional-password', 'image-1', '1'),
      ('fictional-student', 'fictional-password', 'image-2', '2'),
    ]);
    expect(credentials.cookies, _cookies);
    expect(live!.exams.single.admissionNo, 'fictional-admission');
    expect(service.cachedExams(_term), same(live));
    expect(await service.queryExams(_term), same(live));
    final worker = portal.service(await load());
    final cached = (await worker.queryExams(_term))!.exams.single;
    expect(cached.admissionNo, isEmpty);
    expect(cached.note, isEmpty);
    expect(cached.teacher, 'fictional-teacher');
    expect(cached.seat, 'fictional-seat');
    expect(cached.room, '示例考场');
    expect(cached.start, DateTime.utc(2026, 12, 12, 1));
    expect(portal.requests, 1);
    await worker.queryExams(_term, captcha: _unused);
    expect(portal.requests, 2);
    await service.refreshCache();
    final replacement = service.cachedExams(_term)!;
    expect(replacement.queriedAt, live.queriedAt);
    expect(replacement.exams.single.courseName, '示例课程 2');
    expect(replacement.exams.single.admissionNo, isEmpty);
    expect(replacement.exams.single.note, isEmpty);
    for (final key in prefs.getKeys()) {
      expect(
        '$key ${prefs.get(key)}',
        isNot(
          matches(
            RegExp(r'fictional-(admission|note|student|password|cookie)'),
          ),
        ),
      );
    }
  });

  test(
    'a fresh snapshot loaded inside the claim skips the timetable lease',
    () async {
      await service.queryExams(_term);
      final key = prefs.getKeys().singleWhere(
        (key) => key.startsWith('cache.exams.'),
      );
      final source = prefs.getString(key)!;
      await prefs.remove(key);
      expect(service.cachedExams(_term), isNull);
      SharedPreferences.setMockInitialValues({key: source});
      expect(
        await store.claimRefresh(
          schedule: true,
          expectedRevision: store.revision,
          dailyExams: (semester: _term, now: portal.now),
        ),
        isNull,
      );
      expect(
        (await service.queryExams(_term))!.exams.single.courseName,
        '示例课程 1',
      );
      expect(portal.requests, 1);
    },
  );

  test(
    'expired cookies never start silent login and a manual request can recover',
    () async {
      portal.onFetch = () async =>
          throw const ScheduleSessionExpiredException();
      await expectLater(
        service.queryExams(_term),
        throwsA(isA<ScheduleSessionExpiredException>()),
      );
      expect(await service.queryExams(_term), isNull);
      expect(portal.challenges, 0);
      expect(portal.logins, isEmpty);
      await service.queryExams(
        _term,
        captcha: (_, _) async {
          portal.onFetch = null;
          return 7;
        },
      );
      expect(portal.logins.single.$4, '7');
      expect(portal.requests, 3);
    },
  );

  test(
    'cancellation and password rejection never trigger an automatic retry',
    () async {
      credentials.cookies = null;
      await expectLater(
        service.queryExams(_term, captcha: (_, _) async => null),
        throwsA(isA<LoginException>()),
      );
      expect(portal.logins, isEmpty);
      portal.loginError = const PasswordRejectedException();
      await expectLater(
        service.queryExams(_term, captcha: (_, _) async => 5),
        throwsA(isA<PasswordRejectedException>()),
      );
      expect(portal.logins, hasLength(1));
      expect(store.passwordRejected, isTrue);
      expect(credentials.cookies, isNull);
    },
  );

  test(
    'night window blocks requests even when it starts during captcha entry',
    () async {
      portal.now = DateTime.utc(2026, 12, 1, 13);
      expect(await service.queryExams(_term), isNull);
      await expectLater(
        service.querySchedule(_other, captcha: _unused),
        throwsA(isA<SchedulePausedException>()),
      );
      portal.now = DateTime.utc(2026, 12, 1, 21, 59);
      expect(await service.queryExams(_term), isNull);
      expect(portal.requests, 0);
      portal.now = DateTime.utc(2026, 12, 1, 22);
      await service.queryExams(_term);
      credentials.cookies = null;
      await expectLater(
        service.queryExams(
          _term,
          captcha: (_, _) async {
            portal.now = DateTime.utc(2026, 12, 2, 13);
            return 1;
          },
        ),
        throwsA(isA<SchedulePausedException>()),
      );
      expect(portal.logins, isEmpty);
      expect(
        (await service.queryExams(_term))!.exams.single.courseName,
        '示例课程 1',
      );
    },
  );

  test(
    'switching accounts separates daily requests and cached results',
    () async {
      await service.queryExams(_term);
      await store.updateAccount(
        'fictional-other',
        password: 'fictional-password',
      );
      expect(service.cachedExams(_term), isNull);
      credentials.cookies = _cookies;
      await service.queryExams(_term);
      expect(service.cachedExams(_term)!.exams.single.courseName, '示例课程 2');
      await store.updateAccount(
        'fictional-student',
        password: 'fictional-password',
      );
      expect(
        (await service.queryExams(_term))!.exams.single.courseName,
        '示例课程 1',
      );
      expect(service.cachedExams(_term)!.exams.single.admissionNo, isEmpty);
      expect(portal.requests, 2);
    },
  );

  test('a different engine changing identity prevents submitting or saving stale work', () async {
    final other = await load();
    credentials.cookies = null;
    await expectLater(
      service.queryExams(
        _term,
        captcha: (_, _) async {
          await other.updatePassword('fictional-new');
          return 4;
        },
      ),
      throwsA(isA<ScheduleException>()),
    );
    expect(portal.logins, isEmpty);
    credentials.cookies = _cookies;
    portal.onFetch = () => other.updateAccount('fictional-switch');
    await expectLater(
      portal.service(await load()).queryExams(_term),
      throwsA(isA<ScheduleException>()),
    );
    expect(credentials.cookies, isNull);
    expect(service.cachedExams(_term), isNull);
    expect(other.examCache(_term).data, isNull);
  });

  test(
    'resume reloads preferences before notifying and never queries the portal',
    () async {
      final worker = portal.service(await load());
      await worker.queryExams(_term);
      final key = prefs.getKeys().singleWhere(
        (key) => key.startsWith('cache.exams.'),
      );
      final source = prefs.getString(key)!;
      SharedPreferences.setMockInitialValues({
        key: source.replaceFirst('示例课程 1', '后台示例'),
      });
      final seen = <String>[];
      service.addListener(
        () => seen.add(service.cachedExams(_term)!.exams.single.courseName),
      );
      await service.refreshCache();
      expect(seen, ['后台示例']);
      expect(portal.requests, 1);
    },
  );

  test(
    'preview validates semester and week without touching the saved schedule',
    () async {
      await store.saveSchedule(_schedule(_term));
      final original = store.schedule;
      final snapshot = prefs.getString(SettingsStore.scheduleKey);
      for (final week in [null, 1, 53]) {
        final value = await service.querySchedule(
          _other,
          week: week,
          captcha: _unused,
        );
        expect(value.semester, _other);
      }
      for (final week in [0, 54]) {
        await expectLater(
          service.querySchedule(_other, week: week, captcha: _unused),
          throwsA(isA<ScheduleException>()),
        );
      }
      await expectLater(
        service.queryExams('2026-2028-2'),
        throwsA(isA<ScheduleException>()),
      );
      expect(portal.previews, [(_other, null), (_other, 1), (_other, 53)]);
      expect(store.schedule, same(original));
      expect(prefs.getString(SettingsStore.scheduleKey), snapshot);
      expect(store.scheduleAutoSyncAttempt, isNull);
      expect(store.scheduleArchives, isEmpty);
    },
  );

  test(
    'wrong semester and failed manual fetch never replace old data or cookies',
    () async {
      await service.queryExams(_term);
      credentials.cookies = null;
      portal.returnedTerm = _other;
      await expectLater(
        service.queryExams(_term, captcha: (_, _) async => 1),
        throwsA(isA<ScheduleException>()),
      );
      expect(credentials.cookies, isNull);
      expect(service.cachedExams(_term)!.exams.single.courseName, '示例课程 1');
      expect(service.cachedExams(_other), isNull);
    },
  );
}
