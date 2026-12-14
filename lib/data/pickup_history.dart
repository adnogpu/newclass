import 'dart:convert';

import 'package:campus_bridge/campus_bridge.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'pickup_api.dart';

enum PickupGroup {
  available,
  pending,
  collected;

  static PickupGroup of(int? saved, bool elsewhere) {
    if (elsewhere || saved == 0) return available;
    if (saved == 1) return collected;
    return pending;
  }
}

extension PickupGroupForResult on PickupResult {
  PickupGroup get group => PickupGroup.of(saved, isElsewhere);
}

String pickupOrderTail(String order) =>
    order.length <= 6 ? order : order.substring(order.length - 6);

class PickupHistoryEntry {
  const PickupHistoryEntry({
    required this.orderSn,
    required this.cabinetName,
    required this.box,
    required this.pickupCode,
    required this.saved,
    required this.otherCabinet,
    required this.queriedAt,
  });

  final String orderSn;
  final String cabinetName;
  final String box;
  final String pickupCode;
  final int? saved;
  final String otherCabinet;
  final DateTime queriedAt;

  bool get isElsewhere => otherCabinet.isNotEmpty;

  String get title {
    if (isElsewhere) return otherCabinet;
    return cabinetName.isEmpty ? '取餐柜' : cabinetName;
  }

  String get statusLabel {
    if (isElsewhere) return '其他柜机';
    if (saved == 1) return '已取走';
    if (saved == 0) return '在柜中';
    return '状态未知';
  }

  PickupGroup get group => PickupGroup.of(saved, isElsewhere);
  String get orderTail => pickupOrderTail(orderSn);

  PickupResult toResult() => PickupResult(
    orderSn: orderSn,
    cabinet: cabinetName.isEmpty && box.isEmpty
        ? null
        : PickupCabinet(name: cabinetName, box: box, scene: ''),
    pickupCode: pickupCode,
    saved: saved,
    otherCabinet: otherCabinet,
  );

  factory PickupHistoryEntry.fromJson(Map<String, dynamic> json) {
    final orderSn = '${json['orderSn'] ?? ''}'.trim();
    if (!RegExp(r'^\d{6,32}$').hasMatch(orderSn)) {
      throw const FormatException('invalid order number');
    }
    final savedRaw = json['saved'];
    final saved = savedRaw is num
        ? savedRaw.toInt()
        : int.tryParse('${savedRaw ?? ''}');
    return PickupHistoryEntry(
      orderSn: orderSn,
      cabinetName: '${json['cabinetName'] ?? ''}'.trim(),
      box: '${json['box'] ?? ''}'.trim(),
      pickupCode: '${json['pickupCode'] ?? ''}'.trim(),
      saved: saved,
      otherCabinet: '${json['otherCabinet'] ?? ''}'.trim(),
      queriedAt:
          DateTime.tryParse('${json['queriedAt'] ?? ''}') ?? DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() => {
    'orderSn': orderSn,
    'cabinetName': cabinetName,
    'box': box,
    'pickupCode': pickupCode,
    'saved': saved,
    'otherCabinet': otherCabinet,
    'queriedAt': queriedAt.toIso8601String(),
  };
}

// Preferences are cached per Flutter engine. Always reload after taking the
// shared lock, and keep network requests outside this operation.
Future<T> withPickupStore<T>(
  Future<T> Function(SharedPreferences prefs) action,
) => withCacheLock(() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  return action(prefs);
});

class PickupHistoryStore {
  static const key = 'pickup_history';
  static const lastOrderKey = 'pickup_order_sn';
  static const limit = 10;

  Future<List<PickupHistoryEntry>> load() =>
      withPickupStore((prefs) async => _read(prefs));

  List<PickupHistoryEntry> _read(SharedPreferences prefs) {
    try {
      final decoded = jsonDecode(prefs.getString(key) ?? '[]');
      if (decoded is! List) return const [];
      final entries = <PickupHistoryEntry>[];
      for (final item in decoded.whereType<Map<String, dynamic>>()) {
        try {
          entries.add(PickupHistoryEntry.fromJson(item));
        } on FormatException {
          // Keep the other entries if a record was damaged.
        }
      }
      entries.sort((a, b) => b.queriedAt.compareTo(a.queriedAt));
      final seen = <String>{};
      return entries.where((e) => seen.add(e.orderSn)).take(limit).toList();
    } catch (_) {
      return const [];
    }
  }

  Future<List<PickupHistoryEntry>> add(PickupResult result, {DateTime? at}) =>
      withPickupStore((prefs) => addLocked(prefs, result, at: at));

  /// Also used when completing a watch under the same cache lock.
  Future<List<PickupHistoryEntry>> addLocked(
    SharedPreferences prefs,
    PickupResult result, {
    DateTime? at,
    bool rememberInput = true,
  }) async {
    final entry = PickupHistoryEntry(
      orderSn: result.orderSn,
      cabinetName: result.cabinet?.name ?? '',
      box: result.cabinet?.box ?? '',
      pickupCode: result.pickupCode,
      saved: result.saved,
      otherCabinet: result.otherCabinet,
      queriedAt: at ?? DateTime.now(),
    );
    final next = [
      entry,
      ..._read(prefs).where((item) => item.orderSn != result.orderSn),
    ].take(limit).toList();
    await prefs.setString(key, jsonEncode(next));
    if (rememberInput) await prefs.setString(lastOrderKey, result.orderSn);
    return next;
  }

  Future<void> remove(String orderSn) => withPickupStore((prefs) async {
    final next = _read(prefs)
        .where((entry) => entry.orderSn != orderSn)
        .toList();
    await prefs.setString(key, jsonEncode(next));
    if (prefs.getString(lastOrderKey) == orderSn) {
      await prefs.remove(lastOrderKey);
    }
  });

  Future<void> clear() => withPickupStore((prefs) async {
    await prefs.remove(key);
    await prefs.remove(lastOrderKey);
  });
}
