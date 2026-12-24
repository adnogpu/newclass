import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

bool isHandshakeError(Object error) => error is HandshakeException;

http.Client createClient(String requestHost) {
  final inner = HttpClient();
  if (!Platform.isWindows) {
    inner.badCertificateCallback = (certificate, host, port) =>
        host == requestHost;
  }
  inner.connectionTimeout = const Duration(seconds: 20);
  return IOClient(inner);
}
