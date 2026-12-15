import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:workmanager/workmanager.dart';

import '../core/reminders.dart';
import 'pickup_api.dart';
import 'pickup_history.dart';
import 'pickup_orders.dart';

class PickupCheck {
  const PickupCheck._(this.id, this.order, this.until, this.due);

  final String id;
  final String order;
  final DateTime until;
  final DateTime due;

  // Only random session identifiers and scheduling metadata go to Android.
  String get _work => 'newclass.pickup.$id.${due.millisecondsSinceEpoch}';

  Map<String, dynamic> toJson() => {
    'id': id,
    'order': order,
    'until': until.millisecondsSinceEpoch,
    'due': due.millisecondsSinceEpoch,
  };

  factory PickupCheck._read(Map<String, dynamic> json) {
    final id = json['id'] as String;
    final order = json['order'] as String;
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(id) ||
        !PickupOrders.isCandidate(order)) {
      throw const FormatException();
    }
    return PickupCheck._(
      id,
      order,
      DateTime.fromMillisecondsSinceEpoch(json['until'] as int),
      DateTime.fromMillisecondsSinceEpoch(json['due'] as int),
    );
  }
}

class PickupWatch {
  const PickupWatch({
    this.now = DateTime.now,
    this.enable = Reminders.enablePickup,
    this.notify = Reminders.notifyPickup,
    this.schedule = _schedule,
    this.unschedule = _unschedule,
  });

  static const taskName = 'pickup-watch';
  static const duration = Duration(minutes: 30);
  static const interval = Duration(minutes: 5);
  static const limit = 5;
  String _key(PickupStore store) => 'pickup_watch_v1${store.owner.suffix}';
  static int _generation = 0;
  static final cancellations = ValueNotifier<int>(0);

  final DateTime Function() now;
  final Future<bool> Function() enable;
  final Future<bool> Function() notify;
  final Future<void> Function(String name, Duration delay) schedule;
  final Future<void> Function(String name) unschedule;

  static bool get _ios =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
  static Timer? _timer;

  // One wake covers all sessions. The timer runs only while iOS lets Dart run.
  // Persisted deadlines, not the timer, decide which orders may be queried.
  static Future<void> _wake(List<PickupCheck> checks) async {
    _timer?.cancel();
    final next = checks
        .map((c) => c.due)
        .fold<DateTime?>(null, (a, b) => a == null || b.isBefore(a) ? b : a);
    if (next != null) {
      final remaining = next.difference(DateTime.now());
      _timer = Timer(remaining.isNegative ? Duration.zero : remaining, () {
        unawaited(run().catchError((_) {}));
      });
    }
    await Reminders.pickupWake(next);
  }

  static Future<void> _schedule(String name, Duration delay) async {
    if (_ios) return;
    await Workmanager().registerOneOffTask(
      name,
      taskName,
      // Android's plugin takes whole seconds. Never wake before expiry.
      initialDelay: Duration(seconds: (delay.inMilliseconds / 1000).ceil()),
      existingWorkPolicy: ExistingWorkPolicy.keep,
      constraints: Constraints(networkType: NetworkType.connected),
    );
  }

  static Future<void> _unschedule(String name) async {
    if (!_ios) await Workmanager().cancelByUniqueName(name);
  }

  static Future<void> run() async {
    final api = PickupApi();
    try {
      const watch = PickupWatch();
      await watch.checkDue(api.query);
      if (_ios) {
        await withPickupStore((store) => _wake(watch._read(store)));
      }
    } finally {
      api.close();
    }
  }

  static Future<void> cancelAll() async {
    _generation++;
    await const PickupWatch().cancel();
    cancellations.value++;
  }

  List<PickupCheck> _read(PickupStore store) {
    final active = <PickupCheck>[];
    final raw = store.prefs.getStringList(_key(store)) ?? const [];
    final time = now();
    for (final item in raw) {
      try {
        final check = PickupCheck._read(jsonDecode(item));
        if (time.isBefore(check.until) &&
            check.until.difference(time) <= duration &&
            check.due.compareTo(check.until) <= 0) {
          active.add(check);
        }
      } catch (_) {
        // Discard malformed local records without logging their contents.
      }
    }
    return active;
  }

  Future<void> _save(PickupStore store, List<PickupCheck> checks) async {
    final ok = checks.isEmpty
        ? await store.prefs.remove(_key(store))
        : await store.prefs.setStringList(
            _key(store),
            checks.map(jsonEncode).toList(),
          );
    if (!ok) throw StateError('无法保存检查状态');
    if (_ios && schedule == _schedule) await _wake(checks);
  }

  Future<List<PickupCheck>> activeLocked(PickupStore store) async {
    final checks = _read(store);
    if (checks.length !=
        (store.prefs.getStringList(_key(store))?.length ?? 0)) {
      await _save(store, checks);
    }
    return checks;
  }

  Future<List<PickupCheck>> active() async =>
      await withPickupStore(activeLocked) ?? const [];

  Future<bool> start(String order, {PickupOwner? expected}) async {
    if (!PickupOrders.isCandidate(order)) return false;
    final generation = _generation;
    final owner = expected ?? await currentPickupOwner();
    if (owner == null || !await enable()) return false;
    final started = await withPickupStore((store) async {
      // The global switch may have been turned off during the permission UI.
      if (generation != _generation) return false;
      final checks = _read(store);
      if (checks.any((check) => check.order == order)) return true;
      if (checks.length >= limit) return false;
      final random = Random.secure();
      final id = List.generate(
        32,
        (_) => random.nextInt(16).toRadixString(16),
      ).join();
      final time = now();
      final check = PickupCheck._(
        id,
        order,
        time.add(duration),
        time.add(interval),
      );
      await schedule(check._work, interval);
      await _save(store, [...checks, check]);
      return true;
    }, expected: owner);
    return started ?? false;
  }

  Future<void> _stop(PickupCheck check) async {
    try {
      await unschedule(check._work);
    } catch (_) {
      // The session was removed first. Even a late worker cannot revive it.
    }
  }

  Future<void> cancel([String? order, PickupOwner? expected]) async {
    final removed = await withPickupStore((store) async {
      final checks = _read(store);
      final removed = checks
          .where((c) => order == null || c.order == order)
          .toList();
      checks.removeWhere(removed.contains);
      await _save(store, checks);
      return removed;
    }, expected: expected);
    if (removed == null) return;
    for (final check in removed) {
      await _stop(check);
    }
  }

  // Multiple one-off tasks may wake together. Reserve each next slot under
  // the cross-engine lock before starting HTTP, so failures (including process
  // death) retry only at the next interval. The final wake removes stale data.
  Future<PickupCheck?> _claim(String id, PickupOwner owner) =>
      withPickupStore<PickupCheck?>((store) async {
        final checks = _read(store);
        final index = checks.indexWhere((c) => c.id == id);
        if (index < 0) return null;
        final check = checks[index];
        final time = now();
        if (time.isBefore(check.due) || !time.isBefore(check.until)) {
          return null;
        }
        final next = time.add(interval);
        final reservation = PickupCheck._(
          id,
          check.order,
          check.until,
          next.isBefore(check.until) ? next : check.until,
        );
        try {
          await schedule(reservation._work, reservation.due.difference(time));
          checks[index] = reservation;
        } catch (_) {
          // Don't advertise an active watch when WorkManager cannot run it.
          checks.removeAt(index);
          await _save(store, checks);
          return null;
        }
        await _save(store, checks);
        return reservation;
      }, expected: owner);

  Future<void> checkDue(Future<PickupResult> Function(String) query) async {
    final batch = await withPickupStore(
      (store) async => (owner: store.owner, checks: await activeLocked(store)),
    );
    if (batch == null) return;
    final owner = batch.owner;
    for (final check in batch.checks) {
      if (now().isBefore(check.due)) continue;
      final reservation = await _claim(check.id, owner);
      if (reservation == null) continue;
      try {
        final result = await query(check.order);
        if (result.group != PickupGroup.pending) {
          await record(result, reservation: reservation, expected: owner);
        }
      } catch (_) {
        // Transient failures and orders not yet found keep their next check.
      }
    }
  }

  /// A manual refresh may also be the first observation of an arrival.
  /// Compare session and reservation after HTTP, before any writes or alerts.
  Future<bool> record(
    PickupResult result, {
    PickupCheck? reservation,
    PickupOwner? expected,
  }) async {
    PickupCheck? stopped;
    final recorded = await withPickupStore((store) async {
      final checks = _read(store);
      final check = checks.where((c) => c.order == result.orderSn).firstOrNull;
      if (reservation != null && check?._work != reservation._work) {
        return false;
      }
      await PickupHistoryStore().addLocked(
        store,
        result,
        at: now(),
        rememberInput: reservation == null,
      );
      if (check == null || result.group == PickupGroup.pending) return true;
      final arrived = result.group == PickupGroup.available;
      if (arrived && now().isBefore(check.until) && !await notify()) {
        // A transient notification failure can retry within the same window.
        return true;
      }
      checks.remove(check);
      await _save(store, checks);
      stopped = check;
      return true;
    }, expected: expected);
    if (stopped != null) await _stop(stopped!);
    return recorded ?? false;
  }
}
