import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;

import '../core/models/academic_term.dart';
import '../core/models/exam_data.dart';
import '../core/models/schedule_data.dart';
import '../core/schedule/schedule_parser.dart';
import '../core/schedule/sync_window.dart';
import 'cas_crypto.dart';
import 'cookie_session.dart';

class ScheduleException implements Exception {
  const ScheduleException(this.message);

  final String message;

  @override
  String toString() => message;
}

class SchedulePausedException extends ScheduleException {
  const SchedulePausedException() : super(ScheduleWindow.message);
}

class ScheduleNetworkException extends ScheduleException {
  const ScheduleNetworkException(super.message);
}

class ScheduleSessionExpiredException extends ScheduleException {
  const ScheduleSessionExpiredException([super.message = '登录状态已失效']);
}

class LoginException extends ScheduleException {
  const LoginException(super.message);
}

class PasswordRejectedException extends LoginException {
  const PasswordRejectedException() : super('账号或密码错误，请在设置中核对后再同步');
}

class ScheduleMaintenanceException extends ScheduleException {
  const ScheduleMaintenanceException() : super('教务系统维护或暂不可用，请稍后再试');
}

class ScheduleBusyException extends ScheduleException {
  const ScheduleBusyException() : super('课表正在同步，请稍后查看');
}

class CaptchaRejectedException extends LoginException {
  const CaptchaRejectedException() : super('验证码错误');
}

class CaptchaChallenge {
  const CaptchaChallenge({required this.uid, required this.imageBytes});

  final String uid;
  final Uint8List imageBytes;
}

class ScheduleApi {
  ScheduleApi({
    CookieSession? session,
    DateTime Function() clock = DateTime.now,
  }) : _clock = clock,
       session = session ?? CookieSession() {
    // A login or redirect chain can straddle the start of the night window.
    this.session.beforeSend = () {
      if (ScheduleWindow.paused(clock())) throw const SchedulePausedException();
    };
  }

  static const casBase = 'https://cas.nustti.edu.cn';
  static const jwBase = 'https://jwgl.nustti.edu.cn';
  static const casService = '$jwBase/sso.jsp';

  final CookieSession session;
  final DateTime Function() _clock;

  bool get hasCookies => session.exportCookies().isNotEmpty;

  void close() => session.close();

  String exportCookiesJson() => jsonEncode(session.exportCookies());

  void importCookiesJson(String raw) {
    if (raw.trim().isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        session.importCookies(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {}
  }

  static final _maintenance = RegExp(
    r'系统正在维护|系统维护中|正在升级维护|系统升级中|服务暂停|暂停服务|维护期间|系统维护公告|service unavailable|under maintenance|scheduled maintenance',
    caseSensitive: false,
  );

  String _checkedBody(http.Response response) {
    final body = utf8.decode(response.bodyBytes, allowMalformed: true);
    if (response.statusCode == 408) {
      throw const ScheduleNetworkException('连接超时，请稍后重试');
    }
    if (response.statusCode >= 500 ||
        response.statusCode == 429 ||
        (!body.contains('kbtable') && _maintenance.hasMatch(body))) {
      throw const ScheduleMaintenanceException();
    }
    return body;
  }

  Future<CaptchaChallenge> fetchCaptcha() async {
    try {
      final uri = Uri.parse('$casBase/lyuapServer/kaptcha').replace(
        queryParameters: {
          'uid': '',
          '_t': '${DateTime.now().millisecondsSinceEpoch}',
        },
      );
      final response = await session.get(
        uri,
        headers: {'Referer': '$casBase/lyuapServer/login'},
      );
      final body = _checkedBody(response);
      if (response.statusCode >= 400) {
        throw const ScheduleException('验证码加载失败');
      }
      final decoded = jsonDecode(body);
      if (decoded is! Map) {
        throw const ScheduleException('验证码返回异常');
      }
      final uid = '${decoded['uid'] ?? ''}';
      final content = '${decoded['content'] ?? ''}';
      if (uid.isEmpty || content.isEmpty) {
        throw const ScheduleException('验证码返回异常');
      }
      final comma = content.indexOf(',');
      final base64Part = comma >= 0 ? content.substring(comma + 1) : content;
      return CaptchaChallenge(uid: uid, imageBytes: base64Decode(base64Part));
    } on FormatException {
      throw const ScheduleException('验证码返回异常');
    } on ScheduleException {
      rethrow;
    } on TimeoutException {
      throw const ScheduleNetworkException('连接超时，请稍后重试');
    } catch (_) {
      throw const ScheduleNetworkException('网络连接失败，请稍后重试');
    }
  }

  Future<void> login({
    required String username,
    required String password,
    required String captchaUid,
    required String answer,
  }) async {
    try {
      final ticket = await requestServiceTicket(
        service: casService,
        username: username,
        password: password,
        captchaUid: captchaUid,
        answer: answer,
      );
      await _ssoToJw(ticket);
    } on ScheduleException {
      rethrow;
    } on TimeoutException {
      throw const ScheduleNetworkException('连接超时，请稍后重试');
    } catch (_) {
      throw const ScheduleNetworkException('网络连接失败，请稍后重试');
    }
  }

  /// Each portal needs its own single-use ticket, including its exact service URL.
  Future<String> requestServiceTicket({
    required String service,
    required String username,
    required String password,
    required String captchaUid,
    required String answer,
  }) async {
    try {
      final serverMs = await _serverMilliseconds();
      final token = CasCrypto.rawRsaHex('lyasp$serverMs');
      final referer =
          '$casBase/lyuapServer/login?service=${Uri.encodeComponent(service)}';
      final response = await session.post(
        Uri.parse('$casBase/lyuapServer/v1/tickets'),
        followRedirects: false,
        headers: {
          'Origin': casBase,
          'Referer': referer,
          'X-Requested-With': 'XMLHttpRequest',
          'Content-Type': 'application/x-www-form-urlencoded;charset=UTF-8',
          'loginUserToken': token,
        },
        form: {
          'username': username,
          'password': CasCrypto.rawRsaHex(password),
          'service': service,
          'loginType': '',
          'id': captchaUid,
          'code': answer,
        },
      );

      final decoded = _decodeJson(response);
      final ticket = '${decoded['ticket'] ?? ''}';
      final tgt = '${decoded['tgt'] ?? ''}';
      if (ticket.isNotEmpty) return ticket;
      if (tgt.isNotEmpty) return await _exchangeTicket(tgt, referer, service);
      final data = decoded['data'];
      final code = (data is Map ? data['code'] : null) ?? decoded['code'];
      final meta = decoded['meta'];
      final message =
          '${(meta is Map ? meta['message'] : null) ?? decoded['message'] ?? ''}';
      // Never display a server-supplied message or retry an unknown rejection.
      if (code == 'PASSERROR' ||
          RegExp(r'密码.{0,5}(错误|不正确)').hasMatch(message)) {
        throw const PasswordRejectedException();
      }
      if (code == 'CODEFALSE' ||
          RegExp(r'验证码.{0,5}(错误|失效|过期|不正确)').hasMatch(message)) {
        throw const CaptchaRejectedException();
      }
      if (message.contains('维护') || code == 'MAINTENANCE') {
        throw const ScheduleMaintenanceException();
      }
      throw const LoginException('登录失败，请稍后重试');
    } on ScheduleException {
      rethrow;
    } on TimeoutException {
      throw const ScheduleNetworkException('连接超时，请稍后重试');
    } catch (_) {
      throw const ScheduleNetworkException('网络连接失败，请稍后重试');
    }
  }

  Future<ScheduleData> fetchSchedule() =>
      _schedule(AcademicTerm.current(_clock()), automatic: true);

  Future<ScheduleData> fetchTermSchedule(String semester, {int? week}) =>
      _schedule(semester, week: week);

  Future<ScheduleData> _schedule(
    String semester, {
    int? week,
    bool automatic = false,
  }) async {
    _checkSemester(semester);
    if (week != null && (week < 1 || week > 53)) {
      throw const ScheduleException('周次应在 1 至 53 之间');
    }
    final uri = Uri.parse('$jwBase/jsxsd/xskb/xskb_list.do');
    var page = await _queryPage(uri);
    final selected = ScheduleParser.formValue(page, 'xnxq01id');
    if (selected == null && page.querySelector('table#kbtable') == null) {
      throw const ScheduleException('课表页面异常，请稍后重试');
    }
    // Only the original no-argument API accepts a legacy, unlabelled GET.
    final legacy = automatic && selected == null;
    if (week != null || (!legacy && selected != semester)) {
      page = await _queryPage(
        uri,
        form: {
          'jx0404id': '',
          'cj0701id': '',
          'zc': week?.toString() ?? '',
          'xnxq01id': semester,
          'kbjcmsid': ScheduleParser.formValue(page, 'kbjcmsid') ?? '',
        },
      );
      if (ScheduleParser.formValue(page, 'xnxq01id') != semester) {
        throw const ScheduleException('教务返回的课表学期与查询不符');
      }
      final selectedWeek = ScheduleParser.formValue(page, 'zc');
      if (week != null &&
          selectedWeek != null &&
          int.tryParse(selectedWeek) != week) {
        throw const ScheduleException('教务返回的课表周次与查询不符');
      }
    }
    try {
      final data = ScheduleParser.parseDocument(
        page,
        fetchedAt: _clock(),
        week: week,
      );
      if (!legacy && data.slots.isEmpty) {
        final table = page.querySelector('table#kbtable')!;
        if (!RegExp(r'未查询到数据|暂无课程|暂无数据|没有课程').hasMatch(table.text)) {
          throw const ScheduleException('课表缺少节次信息，请稍后重试');
        }
      }
      return data;
    } on ScheduleParseException catch (error) {
      throw ScheduleException(error.message);
    }
  }

  Future<ExamData> fetchExams(String semester) async {
    _checkSemester(semester);
    final uri = Uri.parse('$jwBase/jsxsd/xsks/xsksap_list');
    final exams = <Exam>[];
    for (final (code, type) in const [('1', '期初'), ('2', '期中'), ('3', '期末')]) {
      final page = await _queryPage(
        uri,
        referer: '$jwBase/jsxsd/xsks/xsksap_query',
        form: {
          'xqlbmc': type,
          'sxxnxq': '',
          'dqxnxq': '',
          'ckbz': '',
          'xnxqid': semester,
          'xqlb': code,
        },
      );
      // Some exam lists contain only the table. Check any echoed filters.
      for (final (name, expected) in [
        ('xnxqid', semester),
        ('xnxq01id', semester),
        ('xqlb', code),
        ('xqlbmc', type),
      ]) {
        final actual = ScheduleParser.formValue(page, name);
        if (actual != null && actual != expected) {
          throw ScheduleException('教务返回的$type考试与查询条件不符');
        }
      }
      exams.addAll(_readExams(page, type));
    }
    exams.sort((a, b) {
      final left = a.start;
      final right = b.start;
      if (left == null) return right == null ? 0 : 1;
      return right == null ? -1 : left.compareTo(right);
    });
    return ExamData(
      semester: semester,
      queriedAt: _clock().toUtc(),
      exams: exams,
    );
  }

  static void _checkSemester(String semester) {
    if (!AcademicTerm.valid(semester)) throw const ScheduleException('学期格式有误');
  }

  static final _noExams = RegExp(
    r'^(?:未查询到|未查到|没有查询到|暂无|没有|无)(?:任何|相关|符合条件的)?(?:数据|记录|考试安排|考试)[！!。.]?$',
  );

  static List<Exam> _readExams(dom.Document page, String type) {
    final table = page.querySelector('table#dataList');
    final error = ScheduleException('$type考试表格异常，请稍后重试');
    if (table == null) throw error;
    // Keep the date and time separate when the portal wraps them onto two lines.
    for (final br in table.querySelectorAll('br')) {
      br.replaceWith(dom.Text(' '));
    }
    final headers = table
        .querySelectorAll('th')
        .map((cell) => cell.text.replaceAll(RegExp(r'\s+'), ''))
        .toList();
    if (!headers.contains('课程名称') || !headers.contains('考试时间')) throw error;

    final exams = <Exam>[];
    var markedEmpty = false;
    for (final row in table.querySelectorAll('tr')) {
      final cells = row
          .querySelectorAll('td')
          .map((cell) => cell.text.replaceAll(RegExp(r'\s+'), ' ').trim())
          .toList();
      if (cells.isEmpty) continue;
      if (_noExams.hasMatch(cells.join().replaceAll(RegExp(r'\s+'), ''))) {
        if (exams.isNotEmpty) throw error;
        markedEmpty = true;
        continue;
      }
      if (markedEmpty || cells.length != headers.length) throw error;
      final fields = Map.fromIterables(headers, cells);
      if (fields['课程名称']!.isEmpty) throw error;
      exams.add(
        Exam(
          type: type,
          courseName: fields['课程名称']!,
          courseCode: fields['课程编号'] ?? '',
          teacher: fields['授课教师'] ?? '',
          campus: fields['校区'] ?? '',
          examCampus: fields['考场校区'] ?? '',
          session: fields['考试场次'] ?? '',
          examTime: fields['考试时间']!,
          room: fields['考场'] ?? '',
          seat: fields['座位号'] ?? '',
          admissionNo: fields['准考证号'] ?? '',
          note: fields['备注'] ?? '',
        ),
      );
    }
    return exams;
  }

  Future<dom.Document> _queryPage(
    Uri uri, {
    String? referer,
    Map<String, String>? form,
  }) async {
    final http.Response response;
    try {
      response = form == null
          ? await session.get(uri)
          : await session.post(
              uri,
              form: form,
              headers: {'Referer': referer ?? uri.toString()},
            );
    } on ScheduleException {
      rethrow;
    } on TimeoutException {
      throw const ScheduleNetworkException('连接超时，请稍后重试');
    } catch (_) {
      throw const ScheduleNetworkException('网络连接失败，请稍后重试');
    }
    final html = _checkedBody(response);
    if (response.statusCode == 401 ||
        response.statusCode == 403 ||
        (session.lastUri?.path.toLowerCase().contains('login') ?? false)) {
      throw const ScheduleSessionExpiredException();
    }
    if (response.statusCode != 200) throw const ScheduleException('教务请求失败');
    final page = html_parser.parse(html);
    final table = page.querySelector('table#kbtable, table#dataList');
    if (table == null
        ? html.contains('维护')
        : _maintenance.hasMatch(table.text)) {
      throw const ScheduleMaintenanceException();
    }
    if (RegExp(r'登录(状态)?(已)?(失效|过期)|请重新登录').hasMatch(table?.text ?? html) ||
        (table == null &&
            RegExp(
              r'lyuapServer|统一身份认证|\blogin\b',
              caseSensitive: false,
            ).hasMatch(html))) {
      throw const ScheduleSessionExpiredException();
    }
    return page;
  }

  Future<String> _exchangeTicket(
    String tgt,
    String referer,
    String service,
  ) async {
    final response = await session.post(
      Uri.parse('$casBase/lyuapServer/v1/tickets/${Uri.encodeComponent(tgt)}'),
      followRedirects: false,
      headers: {'Referer': referer},
      form: {'service': service},
    );
    final body = _checkedBody(response);
    final location = response.headers['location'] ?? '';
    final match =
        RegExp(r'ST-[A-Za-z0-9._-]+').firstMatch(location) ??
        RegExp(r'ST-[A-Za-z0-9._-]+').firstMatch(body);
    if (match == null) {
      throw const LoginException('换取登录票据失败');
    }
    return match.group(0)!;
  }

  Future<void> _ssoToJw(String ticket) async {
    final response = await session.get(
      Uri.parse('$jwBase/sso.jsp?ticket=${Uri.encodeComponent(ticket)}'),
    );
    final finalUri = session.lastUri?.toString() ?? '';
    final body = _checkedBody(response);
    if (response.statusCode == 401 ||
        response.statusCode == 403 ||
        session.lastUri?.path.contains('/login') == true) {
      throw const ScheduleSessionExpiredException('登录状态已失效，请稍后重新同步');
    }
    if (!finalUri.contains('xsMain') &&
        !finalUri.contains('jsxsd') &&
        !body.contains('xsMain') &&
        !body.contains('jsxsd')) {
      throw const LoginException('教务系统登录失败');
    }
  }

  Future<int> _serverMilliseconds() async {
    final response = await session.get(Uri.parse('$casBase/'));
    _checkedBody(response);
    final date = parseHttpDate(response.headers['date']);
    return (date ?? DateTime.now()).millisecondsSinceEpoch;
  }

  Map<String, dynamic> _decodeJson(http.Response response) {
    final body = _checkedBody(response);
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    throw const LoginException('登录服务返回异常');
  }
}
