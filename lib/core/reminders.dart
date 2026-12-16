import 'package:campus_bridge/campus_bridge.dart';
import 'package:flutter/services.dart';

import 'models/electricity_balance.dart';
import 'models/electricity_history.dart';

abstract final class Reminders {
  static const _activity = MethodChannel('newclass/native');

  static Future<Map<String, dynamic>> state() => _settings('state');

  static Future<({bool widget, bool briefing})> weatherDemand() async {
    final demand = await _settings('weatherDemand');
    return (
      widget: demand['widget'] == true,
      briefing: demand['briefing'] == true,
    );
  }

  static Future<Map<String, dynamic>> configure(Map<String, dynamic> changes) =>
      _settings('configure', changes);

  static Future<Map<String, dynamic>> _settings(
    String method, [
    Object? args,
  ]) async {
    try {
      return await backgroundChannel.invokeMapMethod<String, dynamic>(
            method,
            args,
          ) ??
          {};
    } on PlatformException {
      return {};
    } on MissingPluginException {
      return {};
    }
  }

  static Future<bool> requestPermission() async {
    try {
      return await _activity.invokeMethod<bool>('requestNotifications') ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  static Future<bool> enablePickup() async {
    if (!await requestPermission()) return false;
    final current = await state();
    if (current['canNotify'] != true) return false;
    return (await configure({'pickup': true}))['pickup'] == true;
  }

  static Future<bool> _send(String method, [Object? args]) async {
    try {
      return await backgroundChannel.invokeMethod<bool>(method, args) ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  // The native scheduler only needs the next wake time, never order data.
  static Future<bool> pickupWake(DateTime? date) =>
      _send('pickupWake', date?.millisecondsSinceEpoch);

  static Future<bool> schedule() => _send('schedule');
  static Future<bool> refreshTasks() => _send('tasks');
  static Future<bool> changes(int count) => _send('changes', count);
  static Future<bool> notifyPickup() => _send('pickup');
  static Future<bool> testBriefing() => _send('testBriefing');
  static Future<void> clearPower() async {
    await _send('clearPower');
  }

  static Future<void> reset() async {
    await _send('reset');
  }

  static Future<void> onPower(
    ElectricityBalance value,
    ElectricityHistory history,
  ) async {
    final degree = double.tryParse(value.degree.trim());
    if (degree == null || !degree.isFinite || history.roomKey == null) return;
    await _send('power', {
      'roomKey': history.roomKey,
      'degree': degree,
      'fetchedAt': value.fetchedAt.millisecondsSinceEpoch,
      'advisory': history.advisory(value.fetchedAt),
    });
  }
}
