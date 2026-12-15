import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/data/pickup_api.dart';
import 'package:newclass/data/pickup_history.dart';
import 'package:newclass/data/pickup_orders.dart';
import 'package:newclass/data/pickup_watch.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _order = '2026121400000037';

PickupResult _result(String order, {int? saved = 0, String other = ''}) =>
    PickupResult(
      orderSn: order,
      cabinet: null,
      pickupCode: '987654',
      saved: saved,
      otherCabinet: other,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DateTime clock;
  late PickupWatch watch;
  late List<String> tasks;
  late List<String> cancelled;
  late int alerts;
  late bool allowed;
  late bool delivered;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    clock = DateTime(2026, 12, 14, 10);
    tasks = [];
    cancelled = [];
    alerts = 0;
    allowed = true;
    delivered = true;
    watch = PickupWatch(
      now: () => clock,
      enable: () async => allowed,
      notify: () async {
        alerts++;
        return delivered;
      },
      schedule: (name, delay) async {
        expect(delay, greaterThan(Duration.zero));
        expect(delay, lessThanOrEqualTo(PickupWatch.interval));
        tasks.add(name);
      },
      unschedule: (name) async => cancelled.add(name),
    );
  });

  group('iOS account isolation', () {
    void account(String value) =>
        FlutterSecureStorage.setMockInitialValues({'academic_account': value});

    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      account('fixture-a');
    });
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    test('history, last input and watches stay with their owner', () async {
      final prefs = await SharedPreferences.getInstance();
      final history = PickupHistoryStore();
      Future<String?> last() =>
          withPickupStore((store) async => history.lastLocked(store));
      await prefs.setString('pickup_order_sn', '2026121400000001');
      await prefs.setString(
        'pickup_history',
        '[{"orderSn":"2026121400000001"}]',
      );
      expect(await history.load(), isEmpty);
      expect(await last(), isEmpty);
      await history.add(_result(_order));
      await watch.start(_order);
      clock = clock.add(PickupWatch.interval);
      account('fixture-b');
      expect(await history.load(), isEmpty);
      expect(await last(), isEmpty);
      expect(await watch.active(), isEmpty);
      await watch.checkDue((_) => fail('Queried another account'));
      await history.clear();
      await watch.cancel();
      account('');
      expect(await history.add(_result(_order)), isEmpty);
      expect(await watch.start(_order), isFalse);
      account(' fixture-a ');
      expect((await history.load()).single.orderSn, _order);
      expect(await last(), _order);
      expect((await watch.active()).single.order, _order);
      expect(prefs.getString('pickup_order_sn'), '2026121400000001');
      expect(prefs.getString('pickup_history'), contains('2026121400000001'));
      expect(prefs.getKeys().join(), isNot(contains('fixture-')));
    });

    test(
      'switch during HTTP rejects alerts and writes, even on return',
      () async {
        final prefs = await SharedPreferences.getInstance();
        await watch.start(_order);
        clock = clock.add(PickupWatch.interval);
        final owner = await currentPickupOwner();
        await watch.checkDue((order) async {
          account('fixture-b');
          await prefs.setInt('settings.identity_revision', 1);
          await watch.start(order);
          return _result(order);
        });
        expect(alerts, 0);
        expect(await PickupHistoryStore().load(), isEmpty);
        expect(await watch.active(), hasLength(1));
        account('fixture-a');
        await prefs.setInt('settings.identity_revision', 2);
        expect(await watch.record(_result(_order), expected: owner), isFalse);
        expect(await PickupHistoryStore().load(), isEmpty);
        expect(alerts, 0);
      },
    );
  });

  test(
    'extracts only whole order candidates and limits after deduplication',
    () {
      final parsed = PickupOrders.parse(
        '手机号 13800138000，+8613800138000，取件码 987654\n'
        '取餐码：123456789123 订单编号：２０２６１２１４００００００３７ $_order\n'
        '电话 008613800138000 订单号: 1234567890\n'
        '123456789012345678901234567890123',
      );
      expect(parsed.orders, [_order, '1234567890']);
      expect(parsed.truncated, isFalse);
      expect(
        PickupOrders.parse('123456,12345678,13800138000,取件码 1234567890').orders,
        isEmpty,
      );
      final many = PickupOrders.parse(
        List.generate(9, (i) => '$_order$i $_order$i').join(','),
      );
      expect(
        many.orders,
        List.generate(PickupOrders.limit, (i) => '$_order$i'),
      );
      expect(many.truncated, isTrue);
    },
  );

  test('permission required, checks are capped and starting twice never extends a session', () async {
    allowed = false;
    expect(await watch.start(_order), isFalse);
    allowed = true;
    expect(await watch.start('13800138000'), isFalse);
    expect(await watch.start('246810'), isFalse);
    expect(tasks, isEmpty);
    expect(await watch.start(_order), isTrue);
    final original = (await watch.active()).single;
    clock = clock.add(const Duration(minutes: 1));
    expect(await watch.start(_order), isTrue);
    expect((await watch.active()).single.until, original.until);
    expect(tasks, hasLength(1));
    for (var i = 1; i < PickupWatch.limit; i++) {
      expect(await watch.start('$_order$i'), isTrue);
    }
    expect(await watch.start('${_order}99'), isFalse);
    await watch.cancel();
    expect(await watch.active(), isEmpty);
    expect(cancelled, tasks);
  });

  test(
    'concurrent workers share the due slot, retry on error, then notify once',
    () async {
      var requests = 0;
      Future<PickupResult> query(String order) async {
        if (++requests == 1) throw const PickupNetworkException('offline');
        return _result(order);
      }

      await watch.start(_order);
      await watch.checkDue(query);
      expect(requests, 0);
      clock = clock.add(PickupWatch.interval);
      await Future.wait([watch.checkDue(query), watch.checkDue(query)]);
      expect(requests, 1);
      expect(alerts, 0);
      expect(tasks.toSet(), hasLength(2));
      clock = clock.add(PickupWatch.interval);
      await Future.wait([watch.checkDue(query), watch.checkDue(query)]);
      expect(requests, 2);
      expect(alerts, 1);
      expect(await watch.active(), isEmpty);
      expect((await PickupHistoryStore().load()).single.orderSn, _order);
      expect(cancelled, [tasks.last]);
      for (final name in [PickupWatch.taskName, ...tasks]) {
        expect(name, isNot(contains(_order)));
        expect(name, isNot(contains('987654')));
      }
    },
  );

  test('late response after cancellation or cancel and restart cannot notify or overwrite history', () async {
    await watch.start(_order);
    clock = clock.add(PickupWatch.interval);
    final started = Completer<void>();
    final response = Completer<PickupResult>();
    final pending = watch.checkDue((order) {
      started.complete();
      return response.future;
    });
    await started.future;
    await watch.cancel(_order);
    await watch.start(_order);
    response.complete(_result(_order));
    await pending;
    expect(await watch.active(), hasLength(1));
    expect(alerts, 0);
    expect(await PickupHistoryStore().load(), isEmpty);
  });

  test(
    'global cancellation also invalidates a pending permission prompt',
    () async {
      final permission = Completer<bool>();
      final pending = PickupWatch(enable: () => permission.future)
          .start(_order);
      await PickupWatch.cancelAll();
      permission.complete(true);
      expect(await pending, isFalse);
      expect(await watch.active(), isEmpty);
    },
  );

  test(
    'checks stop at expiry, even if a response arrives after the deadline',
    () async {
      await watch.start(_order);
      clock = clock.add(const Duration(minutes: 29));
      await watch.checkDue((order) async {
        clock = clock.add(const Duration(minutes: 1));
        return _result(order);
      });
      expect(await watch.active(), isEmpty);
      await watch.checkDue((_) => fail('Expired order was queried'));
      expect(alerts, 0);
      expect(await PickupHistoryStore().load(), isEmpty);
    },
  );

  test('unknown stays pending, collected stops silently, other cabinet counts as arrival', () async {
    await watch.start(_order);
    await watch.record(_result(_order, saved: null));
    expect(await watch.active(), hasLength(1));
    await watch.record(_result(_order, saved: 1));
    expect(await watch.active(), isEmpty);
    expect(alerts, 0);
    await watch.start(_order);
    delivered = false;
    await watch.record(_result(_order, saved: null, other: '其他柜机'));
    expect(await watch.active(), hasLength(1));
    delivered = true;
    clock = clock.add(PickupWatch.interval);
    await watch.checkDue(
      (order) async => _result(order, saved: null, other: '其他柜机'),
    );
    expect(await watch.active(), isEmpty);
    expect(alerts, 2);
  });
}
