import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/storage/settings_store.dart';
import '../../data/pickup_history.dart';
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

class _CampusScreenState extends State<CampusScreen> {
  final _visited = <CampusTab>{};
  final _tabPositions = {for (final tab in CampusTab.values) tab: GlobalKey()};
  final _historyStore = PickupHistoryStore();
  Future<List<PickupHistoryEntry>>? _pickupHistory;
  int? _pickupRevision;

  @override
  void initState() {
    super.initState();
    _visitTab();
  }

  @override
  void didUpdateWidget(covariant CampusScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.tab != oldWidget.tab || (widget.active && !oldWidget.active)) {
      _visitTab();
    }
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
    return Semantics(
      key: _tabPositions[tab],
      button: true,
      selected: selected,
      child: Material(
        color: selected ? colors.primary : Colors.transparent,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('campus-${tab.name}'),
          onTap: () => widget.onSelected(tab),
          child: Container(
            constraints: const BoxConstraints(minWidth: 48, minHeight: 44),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 8),
            child: Text(
              tab.label,
              maxLines: 1,
              style: theme.textTheme.labelLarge?.copyWith(
                color: selected ? colors.onPrimary : colors.onSurfaceVariant,
              ),
            ),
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
    final colors = theme.colorScheme;
    return Material(
      color: colors.surface,
      child: SafeArea(
        bottom: false,
        child: ExcludeFocus(
          excluding: !widget.active,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                child: Material(
                  color: colors.surfaceContainerLow,
                  shape: StadiumBorder(
                    side: BorderSide(color: colors.outlineVariant),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: LayoutBuilder(
                      builder: (context, constraints) => SingleChildScrollView(
                        primary: false,
                        scrollDirection: Axis.horizontal,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            minWidth: constraints.maxWidth,
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                            children: [
                              for (final tab in CampusTab.values)
                                _buildTab(tab, theme),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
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
    final type = Theme.of(context).textTheme;
    final format = DateFormat('yyyy-MM-dd HH:mm');
    return ListView(
      primary: false,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        _CampusSummary(
          tone: _CampusTone.primary,
          title: '剩余电量',
          icon: Icons.bolt_rounded,
          onTap: () => onSelected(CampusTab.electricity),
          details: [
            if (balance == null)
              const Text('暂无电量记录')
            else ...[
              Text(
                '${degree.isEmpty ? '—' : degree} 度',
                style: type.headlineSmall?.copyWith(
                  color: _CampusTone.primary.of(context).ink,
                ),
              ),
              Text('最近查询 ${format.format(balance.fetchedAt.toLocal())}'),
            ],
          ],
        ),
        const SizedBox(height: 12),
        _CampusSummary(
          tone: _CampusTone.secondary,
          title: '空教室查询',
          icon: Icons.meeting_room_outlined,
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute<void>(builder: (_) => const ClassroomsPage()),
          ),
          details: const [Text('按节次、教学楼和座位数查找')],
        ),
        const SizedBox(height: 12),
        _CampusSummary(
          tone: _CampusTone.tertiary,
          title: '校园地图',
          icon: Icons.map_outlined,
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute<void>(builder: (_) => const CampusMapPage()),
          ),
          details: const [Text('离线查看，双指缩放')],
        ),
        const SizedBox(height: 12),
        _CampusPanel(
          tone: _CampusTone.neutral,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const _CampusPanelTitle(
                tone: _CampusTone.neutral,
                icon: Icons.qr_code_rounded,
                title: '快递取件',
              ),
              const SizedBox(height: 12),
              const _IdentityButtons(compact: true),
              if (_isIOS) ...[
                const SizedBox(height: 8),
                const Text('若只打开首页，请在应用内搜索「身份码」。'),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        FutureBuilder<List<PickupHistoryEntry>>(
          future: pickupHistory,
          builder: (context, snapshot) {
            final latest = snapshot.data?.firstOrNull;
            final loading = snapshot.connectionState == ConnectionState.waiting;
            return _CampusSummary(
              tone: _CampusTone.tertiary,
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
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        _CampusSummary(
          tone: _CampusTone.surface,
          title: '打开应用查看身份码',
          icon: Icons.qr_code_rounded,
          details: [
            Text(_isIOS ? '需安装对应应用。若只打开首页，请在应用内搜索「身份码」。' : '需安装对应的 Android 应用'),
          ],
        ),
        const SizedBox(height: 16),
        const _IdentityButtons(),
        if (_isAndroid) ...[
          const SizedBox(height: 16),
          const _CampusSummary(
            tone: _CampusTone.neutral,
            title: '更多快捷入口',
            icon: Icons.touch_app_outlined,
            details: [
              Text('长按桌面上的应用图标，可打开身份码、今日课表或宿舍电量。'),
              Text('下拉展开快捷设置，点「编辑」，将拼多多身份码或淘宝身份码磁贴拖到常用区域。'),
            ],
          ),
        ],
      ],
    );
  }
}

enum _CampusTone {
  surface,
  primary,
  neutral,
  tertiary,
  secondary;

  ({Color panel, Color badge, Color ink}) of(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final (panel, ink) = switch (this) {
      surface => (colors.surfaceContainerLowest, colors.onSurface),
      primary => (colors.primaryContainer, colors.onPrimaryContainer),
      neutral => (colors.surfaceContainer, colors.onSurface),
      tertiary => (colors.tertiaryContainer, colors.onTertiaryContainer),
      secondary => (colors.secondaryContainer, colors.onSecondaryContainer),
    };
    return (panel: panel, badge: Color.lerp(panel, ink, .09)!, ink: ink);
  }
}

class _CampusPanel extends StatelessWidget {
  const _CampusPanel({required this.tone, required this.child, this.onTap});

  final _CampusTone tone;
  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final content = Padding(padding: const EdgeInsets.all(16), child: child);
    return Material(
      color: tone.of(context).panel,
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      child: onTap == null ? content : InkWell(onTap: onTap, child: content),
    );
  }
}

class _CampusSummary extends StatelessWidget {
  const _CampusSummary({
    required this.tone,
    required this.title,
    required this.icon,
    required this.details,
    this.onTap,
  });

  final _CampusTone tone;
  final String title;
  final IconData icon;
  final List<Widget> details;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final type = Theme.of(context).textTheme;
    final ink = tone.of(context).ink;
    return _CampusPanel(
      tone: tone,
      onTap: onTap,
      child: Row(
        children: [
          _CampusBadge(tone: tone, icon: icon),
          const SizedBox(width: 12),
          Expanded(
            child: DefaultTextStyle.merge(
              style: type.bodyMedium?.copyWith(color: ink),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  Text(title, style: type.titleMedium?.copyWith(color: ink)),
                  ...details,
                ],
              ),
            ),
          ),
          if (onTap != null) ...[
            const SizedBox(width: 6),
            Icon(Icons.chevron_right_rounded, color: ink),
          ],
        ],
      ),
    );
  }
}

class _CampusPanelTitle extends StatelessWidget {
  const _CampusPanelTitle({
    required this.tone,
    required this.icon,
    required this.title,
  });

  final _CampusTone tone;
  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        _CampusBadge(tone: tone, icon: icon, size: 36),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            title,
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(color: tone.of(context).ink),
          ),
        ),
      ],
    );
  }
}

class _CampusBadge extends StatelessWidget {
  const _CampusBadge({required this.tone, required this.icon, this.size = 48});

  final _CampusTone tone;
  final IconData icon;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = tone.of(context);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: colors.badge,
        borderRadius: BorderRadius.circular(size * .32),
      ),
      child: Icon(icon, color: colors.ink, size: size * .55),
    );
  }
}

enum _IdentityTarget {
  pinduoduo('拼多多', Icons.shopping_bag_rounded, _CampusTone.tertiary),
  taobao('淘宝', Icons.shopping_cart_rounded, _CampusTone.secondary);

  const _IdentityTarget(this.label, this.icon, this.tone);

  final String label;
  final IconData icon;
  final _CampusTone tone;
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
    final colors = target.tone.of(context);
    final type = Theme.of(context).textTheme;
    return FilledButton.tonal(
      key: ValueKey('identity-${target.name}'),
      onPressed: () => _invoke(context, target),
      style: FilledButton.styleFrom(
        backgroundColor: colors.panel,
        foregroundColor: colors.ink,
        textStyle: compact ? type.labelLarge : type.titleLarge,
        padding: compact
            ? const EdgeInsets.symmetric(horizontal: 10, vertical: 10)
            : const EdgeInsets.all(18),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(compact ? 16 : 24),
        ),
      ),
      child: Row(
        children: [
          _CampusBadge(
            tone: target.tone,
            icon: target.icon,
            size: compact ? 32 : 52,
          ),
          SizedBox(width: compact ? 7 : 14),
          Expanded(child: Text(target.label)),
          const SizedBox(width: 4),
          Icon(Icons.arrow_outward_rounded, size: compact ? 16 : 22),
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
            79 + 3 * MediaQuery.textScalerOf(context).scale(15);
        final sideBySide =
            compact && constraints.maxWidth >= 2 * minCardWidth + gap;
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
