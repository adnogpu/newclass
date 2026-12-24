import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/models/academic_term.dart';
import '../core/models/exam_data.dart';
import '../core/models/schedule_data.dart';
import '../core/schedule/sync_window.dart';
import '../core/storage/settings_store.dart';
import 'cookie_session.dart';
import 'schedule_api.dart';

typedef AcademicCaptcha = Future<int?> Function(
  CaptchaChallenge challenge,
  String? notice,
);

class AcademicService extends ChangeNotifier {
  AcademicService({
    required this.store,
    this.apiFactory,
    this.clock = DateTime.now,
  });

  final SettingsStore store;
  final DateTime Function() clock;
  final ScheduleApi Function()? apiFactory;
  final _live = <String, ({int revision, String id, ExamData data})>{};
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _live.clear();
    super.dispose();
  }

  ExamData? cachedExams(String semester) {
    final cache = store.examCache(semester);
    final live = _live[semester];
    if (live != null &&
        live.revision == store.revision &&
        live.id == cache.id &&
        live.data.queriedAt.isAtSameMomentAs(cache.data!.queriedAt)) {
      return live.data;
    }
    _live.remove(semester);
    return cache.data;
  }

  Future<void> refreshCache() async {
    await store.reloadExamCache();
    for (final semester in _live.keys.toList()) {
      cachedExams(semester);
    }
    if (!_disposed) notifyListeners();
  }

  /// Without a captcha callback, only a saved session can make a daily request.
  /// A skipped check returns null unless today's result is already available.
  Future<ExamData?> queryExams(
    String semester, {
    AcademicCaptcha? captcha,
  }) async {
    var changed = false;
    final result = await _withLease<ExamData?>(semester, (lease) async {
      if (captcha == null && lease == null) {
        final cache = store.examCache(semester);
        return SettingsStore.sameExamDay(cache.succeededAt, clock())
            ? cachedExams(semester)
            : null;
      }
      final data = await _query(
        lease,
        captcha,
        (api) => api.fetchExams(semester),
        semester,
      );
      if (data != null && lease != null && !_disposed) {
        _live[semester] = (
          revision: lease.revision,
          id: lease.token,
          data: data,
        );
        changed = true;
      }
      return data;
    }, daily: captcha == null);
    if (changed && !_disposed) notifyListeners();
    return result;
  }

  Future<ScheduleData> querySchedule(
    String semester, {
    int? week,
    required AcademicCaptcha captcha,
  }) async {
    if (week != null && (week < 1 || week > 53)) {
      throw const ScheduleException('请选择有效的教学周');
    }
    final data = await _withLease(
      semester,
      (lease) => _query(
        lease,
        captcha,
        (api) => api.fetchTermSchedule(semester, week: week),
        semester,
      ),
    );
    return data!;
  }

  // Share the timetable lease because both operations can rotate the same
  // cookies. Claiming it reloads preferences even if another worker owns it.
  Future<T> _withLease<T>(
    String semester,
    Future<T> Function(RefreshLease? lease) action, {
    bool daily = false,
  }) async {
    if (!AcademicTerm.valid(semester)) {
      throw const ScheduleException('请选择有效的学期');
    }
    final revision = store.revision;
    try {
      final lease = await store.claimRefresh(
        schedule: true,
        expectedRevision: revision,
        dailyExams: daily ? (semester: semester, now: clock()) : null,
      );
      final T result;
      try {
        if (_disposed || store.revision != revision) throw _changed;
        result = await action(lease);
      } finally {
        if (lease != null) await store.releaseRefresh(lease);
      }
      if (_disposed || store.revision != revision) throw _changed;
      return result;
    } on ScheduleException {
      rethrow;
    } on TimeoutException {
      throw const ScheduleNetworkException('连接超时，请稍后重试');
    } catch (_) {
      throw const ScheduleNetworkException('教务查询失败，请稍后重试');
    }
  }

  static const _changed = ScheduleException('账号或查询请求已更改，请重新查询');

  Future<void> _check(RefreshLease lease) async {
    if (!await store.ownsRefresh(lease) ||
        _disposed ||
        store.revision != lease.revision) {
      throw _changed;
    }
    if (ScheduleWindow.paused(clock())) throw const SchedulePausedException();
  }

  ScheduleApi _createApi(RefreshLease lease) =>
      apiFactory?.call() ??
      ScheduleApi(
        clock: clock,
        session: CookieSession(
          checkUri: (uri) {
            if (_disposed || store.revision != lease.revision) throw _changed;
            if (uri.scheme != 'https' ||
                uri.userInfo.isNotEmpty ||
                (uri.origin != ScheduleApi.casBase &&
                    uri.origin != ScheduleApi.jwBase)) {
              throw const ScheduleException('教务服务跳转异常');
            }
          },
        ),
      );

  Future<T?> _query<T extends Object>(
    RefreshLease? lease,
    AcademicCaptcha? captcha,
    Future<T> Function(ScheduleApi api) fetch,
    String semester,
  ) async {
    if (ScheduleWindow.paused(clock())) throw const SchedulePausedException();
    if (lease == null) throw const ScheduleBusyException();
    if (store.account.trim().isEmpty) {
      if (captcha == null) return null;
      throw const LoginException('请先在设置中填写教务账号和密码');
    }
    final raw = await store.readScheduleCookies();
    if (captcha == null && (raw == null || raw.trim().isEmpty)) return null;
    final api = _createApi(lease);
    try {
      if (raw != null) api.importCookiesJson(raw);
      T? data;
      if (api.hasCookies) {
        await _check(lease);
        if (captcha == null &&
            !await store.markExamAttempt(lease, semester, clock())) {
          throw _changed;
        }
        try {
          data = await fetch(api);
        } on ScheduleSessionExpiredException {
          if (captcha == null) rethrow;
          api.session.clearCookies();
        }
      }
      final signedIn = data == null;
      if (data == null) {
        if (captcha == null) return null;
        await _login(api, lease, captcha);
        data = await fetch(api);
      }
      if ((data is ScheduleData && data.semester != semester) ||
          (data is ExamData && data.semester != semester)) {
        throw const ScheduleException('教务返回学期与请求不符，请重新查询');
      }
      if (_disposed ||
          !await store.saveAcademicQuery(
            lease,
            completedAt: clock(),
            signedIn: signedIn,
            cookies: api.hasCookies ? api.exportCookiesJson() : null,
            exams: data is ExamData ? data : null,
          )) {
        throw _changed;
      }
      return data;
    } on PasswordRejectedException {
      await store.markPasswordRejected(lease);
      rethrow;
    } finally {
      api.close();
    }
  }

  Future<void> _login(
    ScheduleApi api,
    RefreshLease lease,
    AcademicCaptcha ask,
  ) async {
    await _check(lease);
    if (store.password.isEmpty) throw const LoginException('请先在设置中填写教务账号和密码');
    String? notice;
    for (var attempt = 0; attempt < 4; attempt++) {
      final challenge = await api.fetchCaptcha();
      await _check(lease);
      final answer = await ask(challenge, notice);
      await _check(lease);
      if (answer == null) throw const LoginException('已取消查询');
      try {
        await api.login(
          username: store.account,
          password: store.password,
          captchaUid: challenge.uid,
          answer: '$answer',
        );
        await _check(lease);
        return;
      } on CaptchaRejectedException {
        notice = '验证码错误，请重试';
      }
    }
    throw const CaptchaRejectedException();
  }
}
