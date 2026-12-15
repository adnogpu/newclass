import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/ui/app_ui.dart';
import '../../data/pickup_api.dart';
import '../../data/pickup_history.dart';
import '../../data/pickup_watch.dart';
import '../../data/pickup_orders.dart';

part 'pickup_cards.dart';

class PickupScreen extends StatefulWidget {
  const PickupScreen({
    super.key,
    this.embedded = false,
    this.onHistoryChanged,
    this.watch = const PickupWatch(),
  });

  final bool embedded;
  final VoidCallback? onHistoryChanged;
  final PickupWatch watch;

  @override
  State<PickupScreen> createState() => _PickupScreenState();
}

class _PickupScreenState extends State<PickupScreen> {
  final _controller = TextEditingController();
  final _api = PickupApi();
  final _historyStore = PickupHistoryStore();
  final _results = <String, ({PickupResult? result, String? error})>{};
  PickupOwner? _owner;
  List<PickupHistoryEntry> _history = const [];
  List<PickupCheck> _checks = const [];
  late final AppLifecycleListener _lifecycle;
  Timer? _refresh;
  String? _error;
  bool _loading = false;
  bool _starting = false;
  bool get _busy => _loading || _starting;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _restoreLocalState);
    PickupWatch.cancellations.addListener(_restoreLocalState);
    _restoreLocalState(initial: true);
  }

  Future<void> _restoreLocalState({bool initial = false}) async {
    try {
      final watch = widget.watch;
      final local = await withPickupStore(
        (store) async => (
          owner: store.owner,
          history: _historyStore.readLocked(store),
          last: _historyStore.lastLocked(store),
          checks: await watch.activeLocked(store),
        ),
      );
      if (!mounted) return;
      final history = local?.history ?? const <PickupHistoryEntry>[];
      final checks = local?.checks ?? const <PickupCheck>[];
      final ended = _checks
          .where((c) => !checks.any((next) => c.id == next.id))
          .toList();
      setState(() {
        _checks = checks;
        _history = history;
        if (!initial && _owner != local?.owner) {
          _results.clear();
          _error = null;
          _controller.text = local?.last ?? '';
        } else if (initial && _controller.text.isEmpty) {
          _controller.text = local?.last ?? '';
        }
        _owner = local?.owner;
        for (final check in ended) {
          // Replace stale pending cards if a background check resolved the order.
          final entry = history
              .where((e) => e.orderSn == check.order)
              .firstOrNull;
          if (!_loading &&
              _results.containsKey(check.order) &&
              entry != null &&
              entry.group != PickupGroup.pending &&
              entry.queriedAt.isAfter(
                check.until.subtract(PickupWatch.duration),
              )) {
            _results[check.order] = (result: entry.toResult(), error: null);
          }
        }
      });
      _refresh?.cancel();
      if (checks.isNotEmpty) {
        final earliest = checks
            .map((c) => c.until)
            .reduce((a, b) => a.isBefore(b) ? a : b);
        final remaining = earliest.difference(widget.watch.now());
        const refresh = Duration(seconds: 30);
        _refresh = Timer(
          remaining < refresh ? remaining : refresh,
          _restoreLocalState,
        );
      }
      if (ended.isNotEmpty) widget.onHistoryChanged?.call();
    } catch (_) {
      _message('无法读取本地记录');
    }
  }

  @override
  void dispose() {
    _refresh?.cancel();
    _lifecycle.dispose();
    PickupWatch.cancellations.removeListener(_restoreLocalState);
    _controller.dispose();
    _api.close();
    super.dispose();
  }

  void _message(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _paste() async {
    ClipboardData? data;
    try {
      data = await Clipboard.getData(Clipboard.kTextPlain);
    } catch (_) {
      _message('无法读取剪贴板，请手动粘贴');
      return;
    }
    if (mounted) await _submit(data?.text ?? '', paste: true);
  }

  Future<void> _submit(String text, {bool paste = false}) async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    if (!paste && PickupOrders.isCandidate(text.trim())) {
      await _query([text.trim()]);
      return;
    }
    final parsed = PickupOrders.parse(text);
    if (parsed.orders.isEmpty) {
      setState(
        () => _error = text.trim().isEmpty && !paste
            ? '请输入订单号'
            : '未识别到订单号，请检查是否粘贴了手机号或取件码',
      );
      return;
    }
    final orders = parsed.orders;
    final selected = orders.toSet();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('确认订单号'),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                parsed.truncated
                    ? '已去重，仅列出前 ${PickupOrders.limit} 单。确认后仅发送所选订单号给 AIKS。'
                    : '确认后仅发送所选订单号给 AIKS。',
              ),
              for (final order in orders)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(order),
                  value: selected.contains(order),
                  onChanged: (value) => update(() {
                    if (value == true) {
                      selected.add(order);
                    } else {
                      selected.remove(order);
                    }
                  }),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: selected.isEmpty
                  ? null
                  : () => Navigator.pop(context, true),
              child: const Text('确认查询'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || confirmed != true) return;
    await _query(orders.where(selected.contains).toList());
  }

  Future<void> _query(List<String> orders, {bool retry = false}) async {
    final owner = _owner;
    if (_busy) return;
    setState(() {
      _loading = true;
      _error = null;
      if (!retry) {
        _results.clear();
        _controller.text = orders.join(' ');
      }
      for (final order in orders) {
        _results[order] = (result: null, error: null);
      }
    });
    // Query sequentially to avoid a burst against the cabinet API.
    for (final order in orders) {
      if (owner != await currentPickupOwner() || !mounted) break;
      try {
        final result = await _api.query(order);
        if (!mounted) return;
        try {
          // A manual lookup still works without Keychain access, in memory only.
          if (owner == null) {
            if (await currentPickupOwner() != null) break;
          } else if (!await widget.watch.record(result, expected: owner)) {
            break;
          }
        } catch (_) {
          if (owner != await currentPickupOwner()) break;
          _message('无法保存本次查询');
        }
        if (!mounted || _owner != owner) break;
        setState(() => _results[order] = (result: result, error: null));
      } catch (error) {
        if (owner != await currentPickupOwner() || !mounted) break;
        setState(
          () => _results[order] = (
            result: null,
            error: error is PickupException ? error.message : '查询失败，请稍后重试',
          ),
        );
      }
    }
    if (!mounted) return;
    await _restoreLocalState();
    if (!mounted) return;
    setState(() => _loading = false);
    widget.onHistoryChanged?.call();
  }

  Future<void> _delete([String? order]) async {
    final owner = _owner;
    if (owner == null) return;
    final all = order == null;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(all ? '清空历史订单？' : '删除尾号 ${pickupOrderTail(order)} 的订单？'),
        content: Text(all ? '将移除本地记录并取消全部限时检查。' : '将移除本地记录并取消该订单的限时检查。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    try {
      await widget.watch.cancel(order, owner);
      if (all) {
        await _historyStore.clear(expected: owner);
      } else {
        await _historyStore.remove(order, expected: owner);
      }
      if (!mounted) return;
      setState(() {
        if (all) {
          _results.clear();
          _controller.clear();
        } else {
          _results.remove(order);
          if (_controller.text.contains(order)) {
            _controller.text = _results.keys.join(' ');
          }
        }
      });
      await _restoreLocalState();
      if (mounted) widget.onHistoryChanged?.call();
    } catch (_) {
      _message('删除失败，请重试');
    }
  }

  Future<void> _start(String order) async {
    if (_busy) return;
    setState(() => _starting = true);
    try {
      if (_checks.length >= PickupWatch.limit) {
        _message('最多同时检查 ${PickupWatch.limit} 单');
      } else if (!await widget.watch.start(order, expected: _owner)) {
        _message('未开启检查，请确认通知权限');
      }
      if (mounted) await _restoreLocalState();
    } catch (_) {
      _message('暂时无法开启限时检查');
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  Future<void> _cancel(String order) async {
    try {
      await widget.watch.cancel(order, _owner);
      if (mounted) await _restoreLocalState();
    } catch (_) {
      _message('取消失败，请重试');
    }
  }

  Widget _card(String order) {
    final (:result, :error) = _results[order]!;
    final pending = result == null || result.group == PickupGroup.pending;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: GestureDetector(
        onLongPress: _busy ? null : () => _delete(order),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (result != null)
              _PickupTicket(result: result)
            else
              ListTile(
                title: Text('订单尾号 ${pickupOrderTail(order)}'),
                subtitle: Text(error ?? '查询中…'),
                trailing: error == null
                    ? null
                    : TextButton(
                        onPressed: _busy
                            ? null
                            : () => _query([order], retry: true),
                        child: const Text('重试'),
                      ),
              ),
            if (pending &&
                _owner != null &&
                (error != null || result != null) &&
                PickupOrders.isCandidate(order) &&
                !kIsWeb &&
                (defaultTargetPlatform == TargetPlatform.android ||
                    defaultTargetPlatform == TargetPlatform.iOS) &&
                !_checks.any((c) => c.order == order))
              TextButton.icon(
                onPressed: _busy ? null : () => _start(order),
                icon: const Icon(Icons.notifications_none_rounded, size: 18),
                label: Text(
                  '开启 ${PickupWatch.duration.inMinutes} 分钟检查 · 入柜静音提醒',
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _resetResult() => setState(() {
    _error = null;
    _results.clear();
  });

  Widget _input(ColorScheme scheme) {
    return Material(
      color: scheme.surfaceContainerLowest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _controller,
                    readOnly: _busy,
                    minLines: 1,
                    maxLines: 3,
                    keyboardType: TextInputType.multiline,
                    textInputAction: TextInputAction.search,
                    onSubmitted: _submit,
                    onChanged: (_) => _resetResult(),
                    decoration: InputDecoration(
                      labelText: '订单号',
                      filled: true,
                      fillColor: scheme.surfaceContainerLow,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      suffixIcon: _controller.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: '清空输入',
                              onPressed: _busy
                                  ? null
                                  : () {
                                      _controller.clear();
                                      _resetResult();
                                    },
                              icon: const Icon(Icons.close_rounded, size: 18),
                            ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _busy ? null : () => _submit(_controller.text),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(76, 52),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: _loading
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('查询'),
                ),
              ],
            ),
            Row(
              children: [
                TextButton.icon(
                  onPressed: _busy ? null : _paste,
                  icon: const Icon(Icons.content_paste_rounded, size: 18),
                  label: const Text('粘贴识别'),
                ),
                Expanded(
                  child: Text(
                    '自动去重 · 最多 ${PickupOrders.limit} 单',
                    textAlign: TextAlign.end,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(_error!, style: TextStyle(color: scheme.error)),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surface,
      child: SafeArea(
        top: !widget.embedded,
        left: !widget.embedded,
        right: !widget.embedded,
        bottom: false,
        child: ListView(
          primary: widget.embedded ? false : null,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(20, widget.embedded ? 12 : 24, 20, 24),
          children: [
            if (!widget.embedded) ...[
              const PageHeader(title: '外卖柜查询'),
              const SizedBox(height: 24),
            ],
            _input(scheme),
            for (final check in _checks)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('尾号 ${pickupOrderTail(check.order)} · 检查中'),
                subtitle: Text(
                  defaultTargetPlatform == TargetPlatform.iOS
                      ? '前台约每 ${PickupWatch.interval.inMinutes} 分钟检查，后台由系统安排，可能跳过。${DateFormat('HH:mm').format(check.until)} 结束'
                      : '约每 ${PickupWatch.interval.inMinutes} 分钟一次，${DateFormat('HH:mm').format(check.until)} 结束',
                ),
                onTap: _busy ? null : () => _query([check.order]),
                trailing: TextButton(
                  onPressed: () => _cancel(check.order),
                  child: const Text('取消检查'),
                ),
              ),
            for (final group in PickupGroup.values)
              for (final order in _results.keys)
                if ((_results[order]?.result?.group ?? PickupGroup.pending) ==
                    group)
                  _card(order),
            if (_error == null &&
                _results.isEmpty &&
                _history.isEmpty &&
                _checks.isEmpty) ...[
              const SizedBox(height: 12),
              const _PickupEmptyCard(),
            ],
            if (_history.isNotEmpty) ...[
              const SizedBox(height: 12),
              Material(
                color: scheme.surfaceContainerLowest,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(22),
                  side: BorderSide(color: scheme.outlineVariant),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 2, 6, 0),
                      child: SectionLabel(
                        text: '历史订单',
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '长按删除',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            TextButton(
                              onPressed: _busy ? null : _delete,
                              child: const Text('清空'),
                            ),
                          ],
                        ),
                      ),
                    ),
                    for (final group in PickupGroup.values) ...[
                      if (group == PickupGroup.collected &&
                          _history.any((e) => e.group == group))
                        const Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 8,
                          ),
                          child: SectionLabel(text: '已取订单'),
                        ),
                      for (final entry in _history.where(
                        (e) => e.group == group,
                      )) ...[
                        const Divider(height: 1, indent: 14, endIndent: 14),
                        _HistoryTile(
                          entry: entry,
                          onTap: _busy ? null : () => _query([entry.orderSn]),
                          onDelete: _busy ? null : () => _delete(entry.orderSn),
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
