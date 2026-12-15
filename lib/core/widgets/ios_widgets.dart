import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

abstract final class IOSWidgetBridge {
  static const _channel = MethodChannel('newclass/iosWidgets');
  static bool get isIOS =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  /// The app also consumes these projections for notifications in builds
  /// without a signed widget extension. Never gate publication on status.
  static Future<void> publish(String key, String data) async {
    if (!isIOS) return;
    try {
      await _channel.invokeMethod<void>('publish', {'key': key, 'data': data});
    } on MissingPluginException {
      // Older hosts may not have installed the bridge.
    } on PlatformException {
      // Optional widget storage must not interrupt a successful data refresh.
    }
  }

  static Future<IOSWidgetStatus> status({bool? live}) async {
    try {
      final values = await _channel.invokeMapMethod<String, dynamic>(
        live == null ? 'status' : 'setLive',
        live,
      );
      return IOSWidgetStatus(
        available: values?['available'] == true,
        supported: values?['supported'] == true,
        authorized: values?['authorized'] == true,
        enabled: values?['enabled'] == true,
      );
    } on MissingPluginException {
      return const IOSWidgetStatus();
    } on PlatformException {
      return const IOSWidgetStatus();
    }
  }
}

class IOSWidgetStatus {
  const IOSWidgetStatus({
    this.available = false,
    this.supported = false,
    this.authorized = false,
    this.enabled = false,
  });

  final bool available;
  final bool supported;
  final bool authorized;
  final bool enabled;
}
