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
import 'features/campus/campus_screen.dart';
import 'features/schedule/schedule_screen.dart';
import 'features/settings/settings_screen.dart';
import 'features/setup/setup_screen.dart';
import 'features/update/update_dialog.dart';
import 'theme/app_theme.dart';

part 'main_shell.dart';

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

enum _MainTab { today, week, campus, settings }

typedef _Destination = ({_MainTab main, CampusTab campus});

class _NewClassAppState extends State<NewClassApp> with WidgetsBindingObserver {
  final _destination = ValueNotifier<_Destination>((
    main: _MainTab.today,
    campus: CampusTab.overview,
  ));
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
      var receivedClick = false;
      _widgetClickSubscription = widgetClickStream().listen((uri) {
        if (!mounted || uri == null) return;
        receivedClick = true;
        _applyWidgetUri(uri);
      });
      final initial = await initialWidgetLaunch();
      if (!mounted) return;
      if (!receivedClick) _applyWidgetUri(initial);
    } catch (_) {}
    try {
      await initBackgroundRefresh();
    } catch (_) {}
    try {
      await widget.store.reloadCaches(publish: true);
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
      widget.store
          .reloadCaches()
          .then((_) => widget.scheduleService.maybeDailySilentSync())
          .catchError((_) => false),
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
    if (uri?.scheme != 'newclass') return;
    final previous = _destination.value;
    _destination.value = switch (uri!.host) {
      'electricity' => (main: _MainTab.campus, campus: CampusTab.electricity),
      'schedule' => (main: _MainTab.today, campus: previous.campus),
      'pickup' => (main: _MainTab.campus, campus: CampusTab.pickup),
      'settings' => (main: _MainTab.settings, campus: previous.campus),
      _ => previous,
    };
    if (uri.host == 'schedule' && uri.queryParameters.containsKey('name')) {
      unawaited(_openReminder(uri));
    }
  }

  Future<void> _openReminder(Uri uri) async {
    await widget.store.reloadCaches();
    if (!mounted || _destination.value.main != _MainTab.today) return;
    final overlay = _navigatorKey.currentState?.overlay;
    if (overlay != null) await showReminderCourse(overlay.context, uri);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _widgetClickSubscription?.cancel();
    _destination.dispose();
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
        home: _RootGate(destination: _destination),
      ),
    );
  }
}

class _RootGate extends StatelessWidget {
  const _RootGate({required this.destination});

  final ValueNotifier<_Destination> destination;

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
              ? _MainShell(
                  key: const ValueKey('main'),
                  destination: destination,
                )
              : const SetupScreen(key: ValueKey('setup')),
        );
      },
    );
  }
}
