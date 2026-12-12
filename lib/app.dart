import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'core/background/background_tasks.dart';
import 'core/startup_permissions.dart';
import 'core/storage/settings_store.dart';
import 'core/widgets/widget_bridge.dart';
import 'core/widgets/widget_data.dart';
import 'data/electricity_service.dart';
import 'data/schedule_service.dart';
import 'data/update_service.dart';
import 'features/electricity/electricity_screen.dart';
import 'features/pickup/pickup_screen.dart';
import 'features/schedule/schedule_screen.dart';
import 'features/settings/settings_screen.dart';
import 'features/setup/setup_screen.dart';
import 'features/update/update_dialog.dart';
import 'theme/app_theme.dart';

class NewClassApp extends StatefulWidget {
  const NewClassApp({
    super.key,
    required this.store,
    required this.electricityService,
    required this.scheduleService,
    required this.widgets,
    this.enablePlatformServices = true,
  });

  final SettingsStore store;
  final ElectricityService electricityService;
  final ScheduleService scheduleService;
  final WidgetPublisher widgets;
  final bool enablePlatformServices;

  @override
  State<NewClassApp> createState() => _NewClassAppState();
}

class _NewClassAppState extends State<NewClassApp> with WidgetsBindingObserver {
  final ValueNotifier<int> _tabIndex = ValueNotifier<int>(0);
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  StreamSubscription<Uri?>? _widgetClickSubscription;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.enablePlatformServices) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _initPlatform());
    }
  }

  Future<void> _initPlatform() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      final initial = await initialWidgetLaunch();
      _applyWidgetUri(initial);
      _widgetClickSubscription = widgetClickStream().listen(_applyWidgetUri);
    } catch (_) {}
    try {
      await initBackgroundRefresh();
    } catch (_) {}
    try {
      await widget.widgets.publishAll(
        schedule: widget.store.schedule,
        semesterStart: widget.store.semesterStart,
        balance: widget.store.balance,
      );
    } catch (_) {}
    if (widget.store.isConfigured) {
      _refreshScheduleSilently();
      await _checkForUpdate();
    }
  }

  void _refreshScheduleSilently() {
    if (!widget.enablePlatformServices ||
        kIsWeb ||
        defaultTargetPlatform != TargetPlatform.android ||
        !widget.store.isConfigured) {
      return;
    }
    unawaited(
      widget.scheduleService.maybeDailySilentSync().catchError((_) => false),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshScheduleSilently();
    }
  }

  Future<void> _checkForUpdate() async {
    final service = UpdateService();
    try {
      final info = await service.check();
      if (!mounted || info == null) return;
      final context = _navigatorKey.currentContext;
      if (context == null || !context.mounted) return;
      await showUpdateDialog(context, info);
    } catch (_) {
      // Update checks are best-effort and must not disturb startup.
    } finally {
      service.close();
    }
  }

  void _applyWidgetUri(Uri? uri) {
    if (uri == null) return;
    if (uri.host == 'electricity') {
      _tabIndex.value = 1;
    } else if (uri.host == 'schedule') {
      _tabIndex.value = 0;
    } else if (uri.host == 'settings') {
      _tabIndex.value = 3;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _widgetClickSubscription?.cancel();
    _tabIndex.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<SettingsStore>.value(value: widget.store),
        Provider<ElectricityService>.value(value: widget.electricityService),
        Provider<ScheduleService>.value(value: widget.scheduleService),
        Provider<WidgetPublisher>.value(value: widget.widgets),
      ],
      child: MaterialApp(
        title: 'newclass',
        debugShowCheckedModeBanner: false,
        navigatorKey: _navigatorKey,
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        themeMode: ThemeMode.system,
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: _RootGate(tabIndex: _tabIndex),
      ),
    );
  }
}

class _RootGate extends StatelessWidget {
  const _RootGate({required this.tabIndex});

  final ValueNotifier<int> tabIndex;

  @override
  Widget build(BuildContext context) {
    return Selector<SettingsStore, bool>(
      selector: (_, store) => store.isConfigured,
      builder: (context, configured, _) {
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 350),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          child: configured
              ? MainShell(key: const ValueKey('main'), tabIndex: tabIndex)
              : const SetupScreen(key: ValueKey('setup')),
        );
      },
    );
  }
}

class MainShell extends StatefulWidget {
  const MainShell({super.key, required this.tabIndex});

  final ValueNotifier<int> tabIndex;

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  final List<bool> _loaded = [true, false, false, false];

  @override
  void initState() {
    super.initState();
    final initial = widget.tabIndex.value.clamp(0, 3);
    _loaded[initial] = true;
    widget.tabIndex.addListener(_onTabChanged);
    StartupPermissions.requestOnce();
  }

  void _onTabChanged() {
    final index = widget.tabIndex.value;
    if (index >= 0 && index < _loaded.length && !_loaded[index]) {
      setState(() => _loaded[index] = true);
    }
  }

  @override
  void dispose() {
    widget.tabIndex.removeListener(_onTabChanged);
    super.dispose();
  }

  static const _tabs = [
    (
      label: '课表',
      icon: Icons.calendar_today_outlined,
      active: Icons.calendar_today_rounded,
    ),
    (label: '电费', icon: Icons.bolt_outlined, active: Icons.bolt_rounded),
    (
      label: '外卖柜',
      icon: Icons.inventory_2_outlined,
      active: Icons.inventory_2_rounded,
    ),
    (
      label: '设置',
      icon: Icons.settings_outlined,
      active: Icons.settings_rounded,
    ),
  ];

  void _select(int index) => widget.tabIndex.value = index;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final wide = MediaQuery.sizeOf(context).width >= 840;
    return ValueListenableBuilder<int>(
      valueListenable: widget.tabIndex,
      builder: (context, index, _) => Scaffold(
        body: Row(
          children: [
            if (wide) ...[
              NavigationRail(
                extended: MediaQuery.sizeOf(context).width >= 1100,
                labelType: MediaQuery.sizeOf(context).width >= 1100
                    ? NavigationRailLabelType.none
                    : NavigationRailLabelType.all,
                minExtendedWidth: 186,
                scrollable: true,
                backgroundColor: colors.surfaceContainerLowest,
                selectedIndex: index,
                onDestinationSelected: _select,
                leading: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Icon(
                    Icons.auto_stories_rounded,
                    size: 32,
                    color: colors.primary,
                  ),
                ),
                destinations: [
                  for (final tab in _tabs)
                    NavigationRailDestination(
                      icon: Icon(tab.icon),
                      selectedIcon: Icon(tab.active),
                      label: Text(tab.label),
                    ),
                ],
              ),
              const VerticalDivider(width: 1),
            ],
            Expanded(
              key: const ValueKey('pages'),
              child: IndexedStack(
                index: index,
                sizing: StackFit.expand,
                children: [
                  for (final (i, screen) in const <Widget>[
                    ScheduleScreen(),
                    ElectricityScreen(),
                    PickupScreen(),
                    SettingsScreen(),
                  ].indexed)
                    if (_loaded[i])
                      Align(
                        alignment: Alignment.topCenter,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: i == 0 ? 1160 : 680,
                          ),
                          child: screen,
                        ),
                      )
                    else
                      const SizedBox.shrink(),
                ],
              ),
            ),
          ],
        ),
        bottomNavigationBar: wide
            ? null
            : Stack(
                children: [
                  NavigationBar(
                    selectedIndex: index,
                    onDestinationSelected: _select,
                    destinations: [
                      for (final tab in _tabs)
                        NavigationDestination(
                          icon: Icon(tab.icon),
                          selectedIcon: Icon(tab.active),
                          label: tab.label,
                        ),
                    ],
                  ),
                  const Divider(),
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    height: 3,
                    child: AnimatedAlign(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      alignment: Alignment(
                        index * 2 / (_tabs.length - 1) - 1,
                        -1,
                      ),
                      child: FractionallySizedBox(
                        widthFactor: 1 / _tabs.length,
                        child: Center(
                          child: Container(
                            width: 32,
                            height: 3,
                            decoration: BoxDecoration(
                              color: colors.primary,
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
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
