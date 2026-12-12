import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/ui/app_ui.dart';
import '../../data/pickup_api.dart';
import '../../data/pickup_history.dart';

class PickupScreen extends StatefulWidget {
  const PickupScreen({super.key, this.embedded = false, this.onHistoryChanged});

  final bool embedded;
  final VoidCallback? onHistoryChanged;

  @override
  State<PickupScreen> createState() => _PickupScreenState();
}

class _PickupScreenState extends State<PickupScreen> {
  static const _orderKey = 'pickup_order_sn';

  final TextEditingController _controller = TextEditingController();
  final PickupApi _api = PickupApi();
  final PickupHistoryStore _historyStore = PickupHistoryStore();
  List<PickupHistoryEntry> _history = const [];
  PickupResult? _result;
  String? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _restoreLocalState();
  }

  Future<void> _restoreLocalState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_orderKey) ?? '';
      final history = await _historyStore.load();
      if (!mounted) return;
      setState(() {
        _history = history;
        if (_controller.text.isEmpty && saved.isNotEmpty) {
          _controller.text = saved;
        }
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _controller.dispose();
    _api.close();
    super.dispose();
  }

  Future<void> _query() async {
    if (_loading) return;
    FocusScope.of(context).unfocus();
    final order = _controller.text.trim();
    if (order.isEmpty) {
      setState(() => _error = '请输入订单号');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
      _result = null;
    });
    try {
      final result = await _api.query(order);
      if (!mounted) return;
      setState(() => _result = result);
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_orderKey, order);
        final history = await _historyStore.add(result);
        if (mounted) {
          setState(() => _history = history);
          widget.onHistoryChanged?.call();
        }
      } catch (_) {}
    } on PickupException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = '查询失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _queryHistory(PickupHistoryEntry entry) async {
    if (_loading) return;
    _controller.text = entry.orderSn;
    await _query();
  }

  Future<void> _clearHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_orderKey);
      await _historyStore.clear();
      if (mounted) widget.onHistoryChanged?.call();
    } catch (_) {}
    if (!mounted) return;
    setState(() => _history = const []);
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('历史记录已清空')));
  }

  void _resetResult() {
    setState(() {
      _error = null;
      _result = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: scheme.outlineVariant),
    );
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
            DecoratedBox(
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLowest,
                border: Border.all(color: scheme.outlineVariant),
                borderRadius: BorderRadius.circular(22),
              ),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _controller,
                            readOnly: _loading,
                            keyboardType: TextInputType.number,
                            textInputAction: TextInputAction.search,
                            maxLength: 32,
                            onSubmitted: (_) => _query(),
                            onChanged: (_) => _resetResult(),
                            decoration: InputDecoration(
                              labelText: '订单号',
                              counterText: '',
                              filled: true,
                              fillColor: scheme.surfaceContainerLow,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 14,
                              ),
                              border: border,
                              enabledBorder: border,
                              focusedBorder: border.copyWith(
                                borderSide: BorderSide(
                                  color: scheme.primary,
                                  width: 1.5,
                                ),
                              ),
                              suffixIcon: _controller.text.isEmpty
                                  ? null
                                  : IconButton(
                                      tooltip: '清空',
                                      onPressed: _loading
                                          ? null
                                          : () {
                                              _controller.clear();
                                              _resetResult();
                                            },
                                      icon: const Icon(
                                        Icons.close_rounded,
                                        size: 18,
                                      ),
                                    ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: _loading ? null : _query,
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(76, 52),
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          child: _loading
                              ? const SizedBox.square(
                                  dimension: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Text('查询'),
                        ),
                      ],
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Icon(
                            Icons.error_outline_rounded,
                            size: 18,
                            color: scheme.error,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _error!,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: scheme.error,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (_error == null && _result != null) ...[
              const SizedBox(height: 12),
              _PickupTicket(result: _result!),
            ] else if (_error == null && !_loading && _history.isEmpty) ...[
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
                        trailing: TextButton(
                          onPressed: _loading ? null : _clearHistory,
                          child: const Text('清空'),
                        ),
                      ),
                    ),
                    for (final entry in _history) ...[
                      const Divider(height: 1, indent: 14, endIndent: 14),
                      _HistoryTile(
                        entry: entry,
                        onTap: _loading ? null : () => _queryHistory(entry),
                      ),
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

class _PickupEmptyCard extends StatelessWidget {
  const _PickupEmptyCard();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.brightness == Brightness.light
            ? const Color(0xFFFFEED5)
            : scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            Expanded(
              flex: 3,
              child: Text(
                '输入订单号查询取餐信息',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 128),
                  child: AspectRatio(
                    aspectRatio: 180 / 128,
                    child: CustomPaint(painter: _LockerPainter(scheme)),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HistoryTile extends StatelessWidget {
  const _HistoryTile({required this.entry, required this.onTap});

  final PickupHistoryEntry entry;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final subtitle = [
      '订单尾号 ${entry.orderTail}',
      if (!entry.isElsewhere && entry.box.isNotEmpty) '柜门 ${entry.box}',
    ].join(' · ');
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            const IconBadge(
              icon: Icons.receipt_long_rounded,
              size: 34,
              iconSize: 17,
              radius: 11,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(entry.title, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                _statusBadge(
                  scheme,
                  entry.statusLabel,
                  entry.saved,
                  entry.isElsewhere,
                ),
                const SizedBox(height: 4),
                Text(
                  _historyTimeLabel(entry.queriedAt),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

String _historyTimeLabel(DateTime time) {
  final now = DateTime.now();
  if (DateUtils.isSameDay(time, now)) return DateFormat('HH:mm').format(time);
  if (time.year == now.year) return DateFormat('MM-dd').format(time);
  return DateFormat('yy-MM-dd').format(time);
}

StatusBadge _statusBadge(
  ColorScheme scheme,
  String label,
  int? saved,
  bool elsewhere,
) {
  final color = elsewhere
      ? scheme.tertiary
      : saved == 0
      ? scheme.secondary
      : scheme.onSurfaceVariant;
  return StatusBadge(
    label: label,
    background: color.withValues(alpha: .1),
    foreground: color,
  );
}

class _PickupTicket extends StatelessWidget {
  const _PickupTicket({required this.result});

  final PickupResult result;

  Future<void> _copyCode(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: result.pickupCode));
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('取件码已复制')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final cabinet = result.cabinet;
    final title = result.isElsewhere
        ? result.otherCabinet
        : cabinet?.name.isNotEmpty == true
        ? cabinet!.name
        : '取餐柜';
    final status = result.isElsewhere
        ? '在其他柜机'
        : switch (result.saved) {
            0 => '在柜中',
            1 => '已取走',
            _ => '状态未知',
          };
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    return Material(
      color: scheme.brightness == Brightness.light
          ? const Color(0xFFFCE0DC)
          : Color.alphaBlend(
              scheme.tertiary.withValues(alpha: .12),
              scheme.surface,
            ),
      borderRadius: BorderRadius.circular(22),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 10),
            child: Row(
              children: [
                Icon(
                  Icons.inventory_2_outlined,
                  size: 20,
                  color: scheme.tertiary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(title, style: theme.textTheme.titleMedium),
                ),
                const SizedBox(width: 8),
                _statusBadge(scheme, status, result.saved, result.isElsewhere),
              ],
            ),
          ),
          CustomPaint(
            size: const Size.fromHeight(16),
            painter: _PerforationPainter(scheme),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 10, 18, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (result.isElsewhere)
                  Text('请前往该智能柜取餐', style: muted)
                else if (result.inCabinet) ...[
                  Text('取件码', style: muted),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Expanded(
                        child: FittedBox(
                          alignment: Alignment.centerLeft,
                          fit: BoxFit.scaleDown,
                          child: Text(
                            result.pickupCode.isEmpty ? '—' : result.pickupCode,
                            style: TextStyle(
                              fontSize: 52,
                              letterSpacing: 3,
                              height: 1.1,
                              fontWeight: FontWeight.w700,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                              color: scheme.onSurface,
                            ),
                          ),
                        ),
                      ),
                      if (result.pickupCode.isNotEmpty)
                        IconButton(
                          tooltip: '复制取件码',
                          onPressed: () => _copyCode(context),
                          color: scheme.tertiary,
                          icon: const Icon(Icons.copy_rounded, size: 21),
                        ),
                    ],
                  ),
                ] else
                  Text(result.pickedUp ? '外卖已取走' : '订单状态未知', style: muted),
                if (!result.isElsewhere && cabinet != null) ...[
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Icon(
                        Icons.sensor_door_outlined,
                        size: 18,
                        color: scheme.tertiary,
                      ),
                      const SizedBox(width: 6),
                      Text('柜门', style: muted),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          cabinet.box.isEmpty ? '—' : cabinet.box,
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                    ],
                  ),
                  if (cabinet.scene.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.place_outlined,
                          size: 18,
                          color: scheme.tertiary,
                        ),
                        const SizedBox(width: 6),
                        Expanded(child: Text(cabinet.scene, style: muted)),
                      ],
                    ),
                  ],
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PerforationPainter extends CustomPainter {
  const _PerforationPainter(this.scheme);
  final ColorScheme scheme;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    final paper = Paint()..color = scheme.surface;
    canvas.clipRect(Offset.zero & size);
    canvas.drawCircle(Offset(0, y), y, paper);
    canvas.drawCircle(Offset(size.width, y), y, paper);
    final dash = Paint()
      ..color = scheme.tertiary.withValues(alpha: .45)
      ..strokeWidth = 1;
    for (double x = 16; x + 5 <= size.width - 16; x += 9) {
      canvas.drawLine(Offset(x, y), Offset(x + 5, y), dash);
    }
  }

  @override
  bool shouldRepaint(_PerforationPainter oldDelegate) =>
      scheme != oldDelegate.scheme;
}

class _LockerPainter extends CustomPainter {
  const _LockerPainter(this.scheme);
  final ColorScheme scheme;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 180, size.height / 128);
    canvas.drawCircle(
      const Offset(116, 58),
      48,
      Paint()..color = scheme.tertiary.withValues(alpha: .1),
    );
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 2.3
      ..color = scheme.primary.withValues(alpha: .76);
    void line(double x, double y, double endX, double endY) =>
        canvas.drawLine(Offset(x, y), Offset(endX, endY), pen);
    void box(double x, double y, double width, double height, double radius) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, y, width, height),
          Radius.circular(radius),
        ),
        pen,
      );
    }

    line(9, 114, 169, 114);
    line(21, 120, 41, 120);
    line(133, 120, 149, 120);
    box(32, 14, 84, 100, 6);
    box(39, 21, 70, 15, 3);
    line(45, 28, 57, 28);
    line(97, 28, 102, 28);
    for (double x = 39; x <= 75; x += 36) {
      for (double y = 42; y <= 86; y += 22) {
        box(x, y, 33, 19, 2);
        line(x + 25, y + 7, x + 25, y + 11);
      }
    }
    pen.color = scheme.tertiary;
    final bag = Path()
      ..moveTo(99, 66)
      ..lineTo(145, 66)
      ..lineTo(151, 114)
      ..lineTo(93, 114)
      ..close();
    canvas.drawPath(
      bag,
      Paint()
        ..color = Color.alphaBlend(
          scheme.tertiary.withValues(alpha: .1),
          scheme.surface,
        ),
    );
    canvas.drawPath(bag, pen);
    canvas.drawPath(
      Path()
        ..moveTo(111, 72)
        ..cubicTo(108, 43, 136, 43, 133, 72),
      pen,
    );
    line(139, 67, 141, 105);
    line(141, 105, 134, 114);
    line(141, 105, 150, 113);
    canvas.drawPath(
      Path()
        ..moveTo(107, 91)
        ..quadraticBezierTo(116, 111, 125, 91)
        ..close(),
      pen,
    );
    line(116, 85, 116, 90);
    line(128, 26, 136, 18);
    line(132, 36, 144, 34);
    line(15, 48, 23, 48);
    line(19, 44, 19, 52);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LockerPainter oldDelegate) =>
      scheme != oldDelegate.scheme;
}
