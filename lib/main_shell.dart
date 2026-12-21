part of 'app.dart';

class _MainShell extends StatefulWidget {
  const _MainShell({super.key, required this.destination, required this.now});

  final DateTime Function() now;

  final ValueNotifier<_Destination> destination;

  @override
  State<_MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<_MainShell> with TickerProviderStateMixin {
  static const _pageSpring = SpringDescription(mass: 1.0, stiffness: 680.0, damping: 50.0);
  static const _indicatorSpring = SpringDescription(mass: 1.0, stiffness: 820.0, damping: 57.0);
  static const _liftSpring = SpringDescription(mass: 1.0, stiffness: 520.0, damping: 32.0);

  final Set<_MainTab> _visited = {_MainTab.today};
  late final _pageMotion = AnimationController.unbounded(vsync: this, value: 1.0);
  late final _barPos = AnimationController.unbounded(
    vsync: this,
    value: widget.destination.value.main.index.toDouble(),
  );
  late final _barLift = AnimationController.unbounded(vsync: this, value: 0.0);

  late _MainTab _currentTab;
  _MainTab _scheduleTab = _MainTab.today;
  double _motionDirection = 0;
  bool _reduceMotion = false;
  bool _barDragging = false;
  int _lastDragIdx = 0;

  static const _items = {
    _MainTab.today: (
      label: '今日课表',
      icon: Icons.today_outlined,
      active: Icons.today_rounded,
    ),
    _MainTab.week: (
      label: '课表',
      icon: Icons.grid_view_outlined,
      active: Icons.grid_view_rounded,
    ),
    _MainTab.study: (
      label: '学习',
      icon: Icons.menu_book_outlined,
      active: Icons.menu_book_rounded,
    ),
    _MainTab.campus: (
      label: '校园',
      icon: Icons.account_balance_outlined,
      active: Icons.account_balance_rounded,
    ),
    _MainTab.settings: (
      label: '设置',
      icon: Icons.settings_outlined,
      active: Icons.settings_rounded,
    ),
  };

  @override
  void initState() {
    super.initState();
    _currentTab = widget.destination.value.main;
    _lastDragIdx = _currentTab.index;
    _rememberDestination();
    widget.destination.addListener(_rememberDestination);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (_reduceMotion) {
      _pageMotion.value = 1.0;
      _barPos.value = _currentTab.index.toDouble();
      _barLift.value = 0.0;
    }
  }

  @override
  void dispose() {
    widget.destination.removeListener(_rememberDestination);
    _pageMotion.dispose();
    _barPos.dispose();
    _barLift.dispose();
    super.dispose();
  }

  void _animateIndicatorTo(double target, {double velocity = 0.0}) {
    if (_reduceMotion) {
      _barPos.value = target;
      return;
    }
    _barPos.animateWith(
      SpringSimulation(
        _indicatorSpring,
        _barPos.value,
        target,
        velocity.clamp(-14.0, 14.0),
      ),
    );
  }

  void _setLift(double target) {
    if (_reduceMotion) {
      _barLift.value = target;
      return;
    }
    _barLift.animateWith(
      SpringSimulation(_liftSpring, _barLift.value, target, 0.0),
    );
  }

  void _rememberDestination() {
    final main = widget.destination.value.main;
    _visited.add(main);
    if (main == _MainTab.today || main == _MainTab.week) _scheduleTab = main;
    if (main == _currentTab) return;
    _motionDirection = main.index > _currentTab.index ? 1 : -1;
    _currentTab = main;
    _lastDragIdx = main.index;
    if (!_barDragging) {
      _animateIndicatorTo(main.index.toDouble(), velocity: _barPos.velocity);
    }
    if (!_reduceMotion) {
      _pageMotion.animateWith(SpringSimulation(_pageSpring, 0.0, 1.0, 0.5));
    }
  }

  void _select(_MainTab tab) {
    if (tab != _currentTab) unawaited(AppHaptics.tap());
    FocusManager.instance.primaryFocus?.unfocus();
    widget.destination.value = (
      main: tab,
      campus: widget.destination.value.campus,
    );
  }

  void _selectCampus(CampusTab tab) {
    FocusManager.instance.primaryFocus?.unfocus();
    widget.destination.value = (main: _MainTab.campus, campus: tab);
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 840;
    final extended = width >= 1100;
    final railLabelWidth = MediaQuery.textScalerOf(context).scale(14) * 4;
    return ValueListenableBuilder<_Destination>(
      valueListenable: widget.destination,
      builder: (context, destination, _) {
        final tab = destination.main;
        return AppBackground(
          child: Scaffold(
            backgroundColor: Colors.transparent,
            extendBody: !wide,
            body: Row(
              children: [
                if (wide)
                  SafeArea(
                    right: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(10, 10, 4, 10),
                      child: LiquidGlass(
                        borderRadius: BorderRadius.circular(28),
                        blur: 20,
                        ownBackdrop: true,
                        child: NavigationRail(
                          backgroundColor: Colors.transparent,
                          extended: extended,
                          labelType: extended
                              ? NavigationRailLabelType.none
                              : NavigationRailLabelType.all,
                          minExtendedWidth: (railLabelWidth + 92).clamp(
                            184.0,
                            width / 3,
                          ),
                          scrollable: true,
                          selectedIndex: tab.index,
                          onDestinationSelected: (index) =>
                              _select(_MainTab.values[index]),
                          destinations: [
                            for (final MapEntry(key: item, value: destination)
                                in _items.entries)
                              NavigationRailDestination(
                                icon: Icon(destination.icon),
                                selectedIcon: Icon(destination.active),
                                label: Text(
                                  destination.label,
                                  key: ValueKey('main-${item.name}'),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                Expanded(
                  key: const ValueKey('pages'),
                  child: AnimatedBuilder(
                    animation: _pageMotion,
                    builder: (context, child) {
                      final progress = _pageMotion.value.clamp(0.0, 1.0);
                      return ClipRect(
                        child: FractionalTranslation(
                          translation: Offset(
                            _motionDirection * .026 * (1 - progress),
                            0,
                          ),
                          child: Transform.scale(
                            scale: 0.988 + 0.012 * progress,
                            child: child,
                          ),
                        ),
                      );
                    },
                    child: IndexedStack(
                      index: switch (tab) {
                        _MainTab.today || _MainTab.week => 0,
                        _MainTab.study => 1,
                        _MainTab.campus => 2,
                        _MainTab.settings => 3,
                      },
                      sizing: StackFit.expand,
                      children: [
                        _limit(
                          _scheduleTab == _MainTab.week || width >= 740
                              ? 1160
                              : 680,
                          ScheduleScreen(
                            now: widget.now,
                            showToday: _scheduleTab == _MainTab.today,
                            active: tab == _MainTab.today,
                            onPower: () => _selectCampus(CampusTab.electricity),
                            onPickup: () => _selectCampus(CampusTab.pickup),
                          ),
                        ),
                        if (tab == _MainTab.study)
                          _limit(760, StudyScreen(now: widget.now))
                        else
                          const SizedBox.shrink(),
                        if (_visited.contains(_MainTab.campus))
                          _limit(
                            760,
                            CampusScreen(
                              tab: destination.campus,
                              onSelected: _selectCampus,
                              active: tab == _MainTab.campus,
                            ),
                          )
                        else
                          const SizedBox.shrink(),
                        if (_visited.contains(_MainTab.settings))
                          _limit(680, const SettingsScreen())
                        else
                          const SizedBox.shrink(),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            bottomNavigationBar: wide ? null : _bottomBar(context, tab),
          ),
        );
      },
    );
  }

  Widget _limit(double width, Widget page) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: width),
      child: page,
    ),
  );

  Widget _navigationButton(ThemeData theme, _MainTab item, bool selected) {
    final destination = _items[item]!;
    final colors = theme.colorScheme;
    final foreground = selected ? colors.primary : colors.onSurfaceVariant;
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        key: ValueKey('main-${item.name}'),
        customBorder: const StadiumBorder(),
        onTap: () => _select(item),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 34,
                child: Center(
                  child: LiquidSparkIcon(
                    icon: selected ? destination.active : destination.icon,
                    selected: selected,
                    color: foreground,
                    size: 23,
                    reduceMotion: _reduceMotion,
                  ),
                ),
              ),
              const SizedBox(height: 3),
              Text(
                destination.label,
                textAlign: TextAlign.center,
                style: theme.textTheme.labelMedium?.copyWith(
                  fontSize: 11.7,
                  color: foreground,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 参考 FlClash Liquid Indicator / BiliPai / MIUIX / KernelSU 悬浮液态玻璃底栏：
  /// 实时折射底部滚动内容 + 支持按住液态胶囊左右拖拽切换 + 欠阻尼弹簧速度拉伸
  Widget _bottomBar(BuildContext context, _MainTab tab) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final count = _items.length;
    final maxIdx = (count - 1).toDouble();

    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(15, 0, 15, 10),
      child: Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 4),
        child: LiquidGlass(
          borderRadius: BorderRadius.circular(35),
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
          blur: 22,
          refraction: 1.12,
          ownBackdrop: true,
          child: LayoutBuilder(
            builder: (context, bounds) {
              final slot = bounds.maxWidth / count;
              final baseWidth = (slot * .88).clamp(0.0, 64.0).toDouble();

              return GestureDetector(
                behavior: HitTestBehavior.translucent,
                onHorizontalDragStart: (_) {
                  _barDragging = true;
                  _barPos.stop();
                  _setLift(1.0);
                },
                onHorizontalDragUpdate: (d) {
                  if (!_barDragging || slot <= 0) return;
                  final next = (_barPos.value + d.delta.dx / slot)
                      .clamp(-0.15, maxIdx + 0.15);
                  _barPos.value = next;
                  final nearest = next.round().clamp(0, count - 1);
                  if (nearest != _lastDragIdx) {
                    _lastDragIdx = nearest;
                    _select(_MainTab.values[nearest]);
                  }
                },
                onHorizontalDragEnd: (d) {
                  _barDragging = false;
                  _setLift(0.0);
                  final velSlots =
                      slot > 0 ? d.velocity.pixelsPerSecond.dx / slot : 0.0;
                  final projected = _barPos.value + velSlots * 0.08;
                  final targetIdx = projected.round().clamp(0, count - 1);
                  final targetTab = _MainTab.values[targetIdx];
                  if (targetTab != _currentTab) {
                    _lastDragIdx = targetIdx;
                    _select(targetTab);
                  }
                  _animateIndicatorTo(targetIdx.toDouble(), velocity: velSlots);
                },
                onHorizontalDragCancel: () {
                  _barDragging = false;
                  _setLift(0.0);
                  _animateIndicatorTo(_currentTab.index.toDouble());
                },
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    AnimatedBuilder(
                      animation: Listenable.merge([_barPos, _barLift]),
                      builder: (context, _) {
                        final pos = _reduceMotion
                            ? tab.index.toDouble()
                            : _barPos.value.clamp(-0.18, maxIdx + 0.18);
                        final lift = _barLift.value.clamp(0.0, 1.2);
                        final speed = _barPos.isAnimating ? _barPos.velocity.abs() : 0.0;
                        final stretch = (speed * 2.4 + lift * 6.0).clamp(0.0, 16.0);
                        final scaleY = 1.0 + lift * 0.07 + (speed * 0.01).clamp(0.0, 0.04);
                        final pillWidth = baseWidth + stretch;
                        final start = slot * pos + (slot - pillWidth) / 2;

                        return PositionedDirectional(
                          start: start,
                          top: 6,
                          width: pillWidth,
                          height: 36,
                          child: IgnorePointer(
                            key: const ValueKey('main-indicator'),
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
                                            colors.primaryContainer.withValues(alpha: 0.72),
                                          ]
                                        : [
                                            Colors.white.withValues(alpha: 0.92),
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
                                      blurRadius: 12 + lift * 6,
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
                                          Colors.white.withValues(alpha: dark ? 0.24 : 0.82),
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
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final item in _items.keys)
                          Expanded(
                            child: _navigationButton(theme, item, item == tab),
                          ),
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
}
