import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/storage/settings_store.dart';
import '../../core/ui/app_ui.dart';
import '../../data/pickup_history.dart';
import '../../theme/liquid_glass.dart';
import '../classrooms/classrooms.dart';
import '../electricity/electricity_screen.dart';
import '../pickup/pickup_screen.dart';
import 'campus_map.dart';

enum CampusTab {
  overview('总览'),
  electricity('宿舍电费'),
  identity('快递身份码'),
  pickup('外卖查询');

  const CampusTab(this.label);

  final String label;
}

class CampusScreen extends StatefulWidget {
  const CampusScreen({
    super.key,
    required this.tab,
    required this.onSelected,
    required this.active,
  });

  final CampusTab tab;
  final ValueChanged<CampusTab> onSelected;
  final bool active;

  @override
  State<CampusScreen> createState() => _CampusScreenState();
}

class _CampusScreenState extends State<CampusScreen>
    with TickerProviderStateMixin {
  static const _posSpring = SpringDescription(mass: 1.0, stiffness: 520.0, damping: 34.0);
  static const _liftSpring = SpringDescription(mass: 1.0, stiffness: 500.0, damping: 30.0);

  final _visited = <CampusTab>{};
  final _tabPositions = {for (final tab in CampusTab.values) tab: GlobalKey()};
  final _historyStore = PickupHistoryStore();
  Future<List<PickupHistoryEntry>>? _pickupHistory;
  int? _pickupRevision;

  late final AnimationController _tabPos;
  late final AnimationController _tabLift;
  bool _dragging = false;
  int _lastDragIdx = 0;

  @override
  void initState() {
    super.initState();
    _lastDragIdx = widget.tab.index;
    _tabPos = AnimationController.unbounded(
      vsync: this,
      value: widget.tab.index.toDouble(),
    );
    _tabLift = AnimationController.unbounded(vsync: this, value: 0.0);
    _visitTab();
  }

  @override
  void didUpdateWidget(covariant CampusScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.tab != oldWidget.tab && !_dragging) {
      _lastDragIdx = widget.tab.index;
      _animateTabTo(widget.tab.index.toDouble(), velocity: _tabPos.velocity);
    }
    if (widget.tab != oldWidget.tab || (widget.active && !oldWidget.active)) {
      _visitTab();
    }
  }

  @override
  void dispose() {
    _tabPos.dispose();
    _tabLift.dispose();
    super.dispose();
  }

  void _animateTabTo(double target, {double velocity = 0.0}) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _tabPos.value = target;
      return;
    }
    _tabPos.animateWith(
      SpringSimulation(
        _posSpring,
        _tabPos.value,
        target,
        velocity.clamp(-14.0, 14.0),
      ),
    );
  }

  void _setTabLift(double target) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _tabLift.value = target;
      return;
    }
    _tabLift.animateWith(
      SpringSimulation(_liftSpring, _tabLift.value, target, 0.0),
    );
  }

  void _selectTab(CampusTab tab) {
    if (tab != widget.tab) unawaited(AppHaptics.tap());
    widget.onSelected(tab);
  }

  void _visitTab() {
    if (!widget.active) return;
    final tab = widget.tab;
    _visited.add(tab);
    if (tab == CampusTab.overview) _pickupHistory = _historyStore.load();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.active || widget.tab != tab) return;
      final tabContext = _tabPositions[tab]?.currentContext;
      if (tabContext != null) {
        Scrollable.ensureVisible(tabContext, alignment: .5);
      }
    });
  }

  void _refreshPickupHistory() {
    if (!mounted || !widget.active || widget.tab != CampusTab.overview) return;
    final history = _historyStore.load();
    setState(() {
      _pickupHistory = history;
    });
  }

  Widget _buildPage(CampusTab tab) => switch (tab) {
    CampusTab.overview => _CampusOverview(
      key: ValueKey(_pickupRevision),
      pickupHistory: _pickupHistory!,
      onSelected: widget.onSelected,
    ),
    CampusTab.electricity => ElectricityScreen(
      embedded: true,
      active: widget.active && widget.tab == tab,
    ),
    CampusTab.identity => const _CampusIdentity(),
    CampusTab.pickup => PickupScreen(
      key: ValueKey(_pickupRevision),
      embedded: true,
      onHistoryChanged: _refreshPickupHistory,
    ),
  };

  Widget _buildTab(CampusTab tab, ThemeData theme) {
    final selected = widget.tab == tab;
    final colors = theme.colorScheme;
    return Expanded(
      child: Semantics(
        key: _tabPositions[tab],
        button: true,
        selected: selected,
        child: InkWell(
          key: ValueKey('campus-${tab.name}'),
          customBorder: const StadiumBorder(),
          onTap: () => _selectTab(tab),
          child: SizedBox(
            height: 40,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: AnimatedDefaultTextStyle(
                    duration: const Duration(milliseconds: 150),
                    style: (theme.textTheme.labelLarge ?? const TextStyle()).copyWith(
                      fontSize: 13.5,
                      color: selected ? colors.primary : colors.onSurfaceVariant,
                      fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
                    ),
                    child: Text(tab.label, maxLines: 1),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLiquidTabBar(BuildContext context, ThemeData theme) {
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final count = CampusTab.values.length;
    final maxIdx = (count - 1).toDouble();

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 4),
      child: LiquidGlass(
        borderRadius: BorderRadius.circular(999),
        padding: const EdgeInsets.all(4),
        blur: 20,
        refraction: 1.08,
        shadow: false,
        ownBackdrop: true,
        child: SizedBox(
          height: 40,
          child: LayoutBuilder(
            builder: (context, cons) {
              final slot = cons.maxWidth / count;
              return GestureDetector(
                behavior: HitTestBehavior.translucent,
                onHorizontalDragStart: (_) {
                  _dragging = true;
                  _tabPos.stop();
                  _setTabLift(1.0);
                },
                onHorizontalDragUpdate: (d) {
                  if (!_dragging || slot <= 0) return;
                  final next = (_tabPos.value + d.delta.dx / slot)
                      .clamp(-0.14, maxIdx + 0.14);
                  _tabPos.value = next;
                  final nearest = next.round().clamp(0, count - 1);
                  if (nearest != _lastDragIdx) {
                    _lastDragIdx = nearest;
                    _selectTab(CampusTab.values[nearest]);
                  }
                },
                onHorizontalDragEnd: (d) {
                  _dragging = false;
                  _setTabLift(0.0);
                  final velSlots =
                      slot > 0 ? d.velocity.pixelsPerSecond.dx / slot : 0.0;
                  final projected = _tabPos.value + velSlots * 0.08;
                  final targetIdx = projected.round().clamp(0, count - 1);
                  final targetTab = CampusTab.values[targetIdx];
                  if (targetTab != widget.tab) {
                    _lastDragIdx = targetIdx;
                    _selectTab(targetTab);
                  }
                  _animateTabTo(targetIdx.toDouble(), velocity: velSlots);
                },
                onHorizontalDragCancel: () {
                  _dragging = false;
                  _setTabLift(0.0);
                  _animateTabTo(widget.tab.index.toDouble());
                },
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    AnimatedBuilder(
                      animation: Listenable.merge([_tabPos, _tabLift]),
                      builder: (context, _) {
                        final pos = reduceMotion
                            ? widget.tab.index.toDouble()
                            : _tabPos.value.clamp(-0.16, maxIdx + 0.16);
                        final lift = _tabLift.value.clamp(0.0, 1.2);
                        final speed = _tabPos.isAnimating ? _tabPos.velocity.abs() : 0.0;
                        final stretch = (speed * 2.2 + lift * 6.0).clamp(0.0, 14.0);
                        final scaleY = 1.0 + lift * 0.06 + (speed * 0.008).clamp(0.0, 0.035);
                        final pillW = slot + stretch;
                        final left = pos * slot - stretch * 0.5;
                        return PositionedDirectional(
                          start: left,
                          top: 0,
                          bottom: 0,
                          width: pillW,
                          child: IgnorePointer(
                            child: Transform.scale(
                              scaleY: scaleY,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(999),
                                  gradient: LinearGradient(
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                    colors: dark
                                        ? [
                                            colors.primary.withValues(alpha: 0.34 + lift * 0.12),
                                            colors.primaryContainer.withValues(alpha: 0.74),
                                          ]
                                        : [
                                            Colors.white.withValues(alpha: 0.94),
                                            colors.primaryContainer.withValues(alpha: 0.88),
                                          ],
                                  ),
                                  border: Border.all(
                                    color: Colors.white.withValues(
                                      alpha: dark ? (0.36 + lift * 0.16) : 0.96,
                                    ),
                                    width: 1.1,
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: colors.primary.withValues(
                                        alpha: dark ? (0.24 + lift * 0.12) : (0.14 + lift * 0.08),
                                      ),
                                      blurRadius: 10 + lift * 5,
                                      offset: Offset(0, 3 + lift * 2),
                                    ),
                                  ],
                                ),
                                child: Align(
                                  alignment: Alignment.topCenter,
                                  child: Container(
                                    height: 12,
                                    margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 1),
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(999),
                                      gradient: LinearGradient(
                                        begin: Alignment.topCenter,
                                        end: Alignment.bottomCenter,
                                        colors: [
                                          Colors.white.withValues(alpha: dark ? 0.24 : 0.84),
                                          Colors.white.withValues(alpha: 0.0),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                    Row(
                      children: [
                        for (final tab in CampusTab.values)
                          _buildTab(tab, theme),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isIOS) {
      final revision = context.select((SettingsStore store) => store.revision);
      // IndexedStack keeps both pages alive, including the old FutureBuilder data.
      if (_pickupRevision != null &&
          _pickupRevision != revision &&
          _pickupHistory != null) {
        _pickupHistory = _historyStore.load();
      }
      _pickupRevision = revision;
    }
    final theme = Theme.of(context);
    return Material(
      type: MaterialType.transparency,
      child: SafeArea(
        bottom: false,
        child: ExcludeFocus(
          excluding: !widget.active,
          child: Column(
            children: [
              if (MediaQuery.sizeOf(context).height -
                      MediaQuery.viewInsetsOf(context).bottom >=
                  560)
                const Padding(
                  padding: EdgeInsets.fromLTRB(20, 16, 20, 4),
                  child: PageHeader(title: '校园'),
                ),
              _buildLiquidTabBar(context, theme),
              Expanded(
                child: IndexedStack(
                  index: widget.tab.index,
                  sizing: StackFit.expand,
                  children: [
                    for (final tab in CampusTab.values)
                      TickerMode(
                        key: ValueKey(tab),
                        enabled: widget.active && widget.tab == tab,
                        child: _visited.contains(tab)
                            ? _buildPage(tab)
                            : const SizedBox.shrink(),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CampusOverview extends StatelessWidget {
  const _CampusOverview({
    super.key,
    required this.pickupHistory,
    required this.onSelected,
  });

  final Future<List<PickupHistoryEntry>> pickupHistory;
  final ValueChanged<CampusTab> onSelected;

  @override
  Widget build(BuildContext context) {
    final balance = context.select((SettingsStore store) => store.balance);
    final degree = balance?.displayDegree ?? '';
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final type = theme.textTheme;
    final format = DateFormat('yyyy-MM-dd HH:mm');
    return ListView(
      primary: false,
      padding: EdgeInsets.fromLTRB(
        20,
        12,
        20,
        24 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        Card(
          clipBehavior: Clip.antiAlias,
          child: _CampusSummary(
            title: '剩余电量',
            icon: Icons.bolt_rounded,
            onTap: () => onSelected(CampusTab.electricity),
            details: [
              if (balance == null)
                const Text('暂无电量记录')
              else ...[
                Text(
                  '${degree.isEmpty ? '—' : degree} 度',
                  style: type.headlineMedium?.copyWith(
                    color: colors.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text('最近查询 ${format.format(balance.fetchedAt.toLocal())}'),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              _CampusSummary(
                accent: colors.secondary,
                title: '空教室查询',
                icon: Icons.meeting_room_outlined,
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const ClassroomsPage(),
                  ),
                ),
                details: const [Text('按节次、教学楼和座位数查找')],
              ),
              const Divider(height: 1, indent: 68, endIndent: 16),
              _CampusSummary(
                accent: colors.tertiary,
                title: '校园地图',
                icon: Icons.map_outlined,
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const CampusMapPage(),
                  ),
                ),
                details: const [Text('离线查看，双指缩放')],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.qr_code_rounded,
                      size: 22,
                      color: colors.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(child: Text('快递取件', style: type.titleMedium)),
                  ],
                ),
                const SizedBox(height: 14),
                const _IdentityButtons(compact: true),
                if (_isIOS) ...[
                  const SizedBox(height: 10),
                  Text(
                    '若只打开首页，请在应用内搜索「身份码」。',
                    style: type.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        FutureBuilder<List<PickupHistoryEntry>>(
          future: pickupHistory,
          builder: (context, snapshot) {
            final latest = snapshot.data?.firstOrNull;
            final loading = snapshot.connectionState == ConnectionState.waiting;
            return Card(
              clipBehavior: Clip.antiAlias,
              child: _CampusSummary(
                title: '外卖柜查询',
                icon: Icons.inventory_2_outlined,
                onTap: () => onSelected(CampusTab.pickup),
                details: [
                  if (latest == null)
                    Text(loading ? '正在读取查询记录…' : '暂无查询记录')
                  else ...[
                    Text(
                      '最近查询 · ${latest.statusLabel}',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Text(format.format(latest.queriedAt.toLocal())),
                  ],
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}

bool get _isAndroid =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

bool get _isIOS => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

class IdentityPage extends StatelessWidget {
  const IdentityPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('快递身份码')),
    body: const SafeArea(child: _CampusIdentity()),
  );
}

class _CampusIdentity extends StatelessWidget {
  const _CampusIdentity();

  @override
  Widget build(BuildContext context) {
    return ListView(
      primary: false,
      padding: EdgeInsets.fromLTRB(
        20,
        12,
        20,
        24 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        Card(
          child: _CampusSummary(
            title: '打开应用查看身份码',
            icon: Icons.qr_code_rounded,
            details: [
              Text(
                _isIOS ? '需安装对应应用。若只打开首页，请在应用内搜索「身份码」。' : '需安装对应的 Android 应用',
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        const _IdentityButtons(),
        if (_isAndroid) ...[
          const SizedBox(height: 16),
          const Card(
            child: _CampusSummary(
              title: '更多快捷入口',
              icon: Icons.touch_app_outlined,
              details: [
                Text('长按桌面上的应用图标，可打开身份码、今日课表或宿舍电量。'),
                Text('下拉展开快捷设置，点「编辑」，将拼多多身份码或淘宝身份码磁贴拖到常用区域。'),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _CampusSummary extends StatelessWidget {
  const _CampusSummary({
    required this.title,
    required this.icon,
    required this.details,
    this.accent,
    this.onTap,
  });

  final String title;
  final IconData icon;
  final List<Widget> details;
  final Color? accent;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final color = accent ?? colors.primary;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
        child: Row(
          crossAxisAlignment: onTap == null
              ? CrossAxisAlignment.start
              : CrossAxisAlignment.center,
          children: [
            IconBadge(
              icon: icon,
              color: color,
              background: color.withValues(alpha: .11),
              iconSize: 22,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: DefaultTextStyle.merge(
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: colors.onSurface,
                      ),
                    ),
                    ...details,
                  ],
                ),
              ),
            ),
            if (onTap != null) ...[
              const SizedBox(width: 6),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: colors.outline,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

enum _IdentityTarget {
  pinduoduo('拼多多', Icons.shopping_bag_outlined),
  taobao('淘宝', Icons.shopping_cart_outlined);

  const _IdentityTarget(this.label, this.icon);

  final String label;
  final IconData icon;
}

class _IdentityButtons extends StatelessWidget {
  const _IdentityButtons({this.compact = false});

  final bool compact;

  static const _channel = MethodChannel('newclass/native');

  Future<void> _invoke(
    BuildContext context,
    _IdentityTarget target, {
    bool pin = false,
  }) async {
    if (!_isAndroid && !_isIOS) {
      _showMessage(context, '请在${target.label}应用内查看身份码');
      return;
    }
    final failure = _isIOS
        ? '无法打开${target.label}，请确认已安装应用并在应用内搜索「身份码」。'
        : pin
        ? '无法将${target.label}身份码添加到桌面'
        : '无法打开${target.label}身份码';
    try {
      final accepted = await _channel.invokeMethod<bool>(
        pin ? 'pinCampusIdentity' : 'openCampusIdentity',
        {'target': target.name},
      );
      if (!context.mounted) return;
      if (accepted != true) {
        _showMessage(context, failure);
      } else if (pin) {
        _showMessage(context, '已请求添加${target.label}身份码，请在桌面确认。取消后不会添加。');
      }
    } on PlatformException catch (error) {
      if (!context.mounted) return;
      final message = switch (error.code) {
        _ when _isIOS => failure,
        'activity_not_found' => '未找到可打开身份码的${target.label}应用',
        'security_error' => pin ? '请检查「桌面快捷方式」权限' : '系统限制打开${target.label}',
        'pin_unsupported' => '当前桌面不支持固定快捷方式',
        _ => failure,
      };
      _showMessage(context, message);
    } on MissingPluginException {
      if (context.mounted) _showMessage(context, failure);
    }
  }

  void _showMessage(BuildContext context, String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _sourceCard(BuildContext context, _IdentityTarget target) {
    final colors = Theme.of(context).colorScheme;
    final accent = target == _IdentityTarget.pinduoduo
        ? colors.tertiary
        : colors.secondary;
    final type = Theme.of(context).textTheme;
    return FilledButton.tonal(
      key: ValueKey('identity-${target.name}'),
      onPressed: () => _invoke(context, target),
      style: FilledButton.styleFrom(
        backgroundColor: compact
            ? colors.surfaceContainerLow
            : colors.surfaceContainerLowest,
        foregroundColor: colors.onSurface,
        textStyle: compact ? type.titleSmall : type.titleMedium,
        padding: compact
            ? const EdgeInsets.symmetric(horizontal: 10, vertical: 10)
            : const EdgeInsets.all(18),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(compact ? 15 : 22),
        ),
      ),
      child: Row(
        children: [
          if (compact)
            Icon(target.icon, size: 20, color: accent)
          else
            IconBadge(
              icon: target.icon,
              color: accent,
              background: accent.withValues(alpha: .11),
            ),
          SizedBox(width: compact ? 7 : 14),
          Expanded(child: Text(target.label)),
          const SizedBox(width: 4),
          Icon(
            Icons.arrow_outward_rounded,
            size: compact ? 16 : 20,
            color: colors.onSurfaceVariant,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 8.0;
        final minCardWidth =
            (compact ? 68 : 180) +
            3 * MediaQuery.textScalerOf(context).scale(15);
        final sideBySide = constraints.maxWidth >= 2 * minCardWidth + gap;
        final width = sideBySide
            ? (constraints.maxWidth - gap) / 2
            : constraints.maxWidth;
        return Wrap(
          spacing: gap,
          runSpacing: compact ? gap : 12,
          children: [
            for (final target in _IdentityTarget.values)
              SizedBox(
                width: width,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    _sourceCard(context, target),
                    if (!compact && _isAndroid)
                      TextButton.icon(
                        key: ValueKey('pin-identity-${target.name}'),
                        onPressed: () => _invoke(context, target, pin: true),
                        icon: const Icon(Icons.add_to_home_screen_rounded),
                        label: Text('添加${target.label}身份码到桌面'),
                      ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}
