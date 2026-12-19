import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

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
  }) : session = session ?? CookieSession() {
    // A login or redirect chain can straddle the start of the night window.
    this.session.beforeSend = () {
      if (ScheduleWindow.paused(clock())) throw const SchedulePausedException();
    };
  }

  static const casBase = 'https://cas.nustti.edu.cn';
  static const jwBase = 'https://jwgl.nustti.edu.cn';
  static const casService = '$jwBase/sso.jsp';

  final CookieSession session;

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

  Future<ScheduleData> fetchSchedule() async {
    try {
      final response = await session.get(
        Uri.parse('$jwBase/jsxsd/xskb/xskb_list.do'),
      );
      final html = _checkedBody(response);
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw const ScheduleSessionExpiredException();
      }
      if (response.statusCode >= 400) {
        throw const ScheduleException('课表请求失败');
      }
      if (!html.contains('kbtable')) {
        if (html.contains('维护')) throw const ScheduleMaintenanceException();
        if (html.contains('lyuapServer') ||
            RegExp(
              r'登录(状态)?(已)?(失效|过期)|请重新登录|统一身份认证|\blogin\b',
              caseSensitive: false,
            ).hasMatch(html) ||
            (session.lastUri?.path.toLowerCase().contains('login') ?? false)) {
          throw const ScheduleSessionExpiredException();
        }
        throw const ScheduleException('课表页面异常，请稍后重试');
      }
      return ScheduleParser.parse(html);
    } on ScheduleException {
      rethrow;
    } on TimeoutException {
      throw const ScheduleNetworkException('连接超时，请稍后重试');
    } on ScheduleParseException catch (error) {
      throw ScheduleException(error.message);
    } catch (_) {
      throw const ScheduleNetworkException('网络连接失败，请稍后重试');
    }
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
