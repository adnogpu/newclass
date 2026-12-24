import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart' show MethodChannel, LogicalKeyboardKey;

import 'desktop/desktop_controller.dart';
import 'desktop/windows_update.dart';
import 'desktop/desktop_motion.dart';
import 'desktop/agenda_panel.dart';
import 'features/search/global_search.dart';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'core/background/background_tasks.dart';
import 'core/usage_tracker.dart';
import 'core/ui/app_ui.dart' show AppHaptics;
import 'features/schedule/cat_profile.dart';
import 'core/schedule/sync_window.dart';
import 'core/storage/settings_store.dart';
import 'core/widgets/widget_bridge.dart';
import 'core/widgets/widget_data.dart';
import 'data/electricity_service.dart';
import 'data/academic_service.dart';
import 'data/exam_refresh.dart';
import 'data/schedule_service.dart';
import 'features/calendar/campus_calendar.dart';
import 'features/tasks/tasks.dart';
import 'features/schedule/insights.dart';
import 'features/weather/weather_service.dart';
import 'theme/app_background.dart';
import 'theme/appearance.dart';
import 'features/campus/campus_screen.dart';
import 'features/schedule/schedule_screen.dart';
import 'features/settings/settings_screen.dart';
import 'features/settings/usage_preferences.dart';
import 'features/setup/setup_screen.dart';
import 'features/study/study_screen.dart';
import 'features/update/update_preferences.dart';
import 'theme/app_theme.dart';
import 'theme/liquid_glass.dart';
import 'theme/liquid_navigation.dart';

part 'main_shell.dart';
part 'desktop/desktop_shell.dart';

class NewClassApp extends StatefulWidget {
  const NewClassApp({
    super.key,
    required this.store,
    required this.electricityService,
    required this.scheduleService,
    required this.widgets,
    this.enablePlatformServices = true,
    this.now = DateTime.now,
    this.usage,
    this.desktop,
    this.windowsUpdate,
  });

  final SettingsStore store;
  final ElectricityService electricityService;
  final ScheduleService scheduleService;
  final WidgetPublisher widgets;
  final bool enablePlatformServices;
  final UsageTracker? usage;
  final DesktopController? desktop;
  final WindowsUpdate? windowsUpdate;
  final DateTime Function() now;

  @override
  State<NewClassApp> createState() => _NewClassAppState();
}

enum _MainTab { today, week, study, campus, settings }

typedef _Destination = ({_MainTab main, CampusTab campus});

class _NewClassAppState extends State<NewClassApp> with WidgetsBindingObserver {
  final _destination = ValueNotifier<_Destination>((
    main: _MainTab.today,
    campus: CampusTab.overview,
  ));
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  StreamSubscription<Uri?>? _widgetClickSubscription;

  final _taskShares = TaskShareReceiver();
  late final _academic = AcademicService(
    store: widget.store,
    clock: widget.now,
  );
  Timer? _morningSync;
  int? _lastRevision;
  bool _lastConfigured = false;
  int? _verificationNotice;
  bool _openedFromShortcut = false;

  void _onIdentityChanged() {
    if (_lastRevision == widget.store.revision) return;
    final firstSetup =
        widget.desktop != null && !_lastConfigured && widget.store.isConfigured;
    _lastConfigured = widget.store.isConfigured;
    _lastRevision = widget.store.revision;
    _armMorningSync();
    if (firstSetup) {
      unawaited(refreshCalendar().catchError((_) {}));
      unawaited(refreshWeatherIfNeeded().catchError((_) {}));
    }
    unawaited(syncTasks(widget.store).catchError((_) {}));
  }

  void _refreshPlanner() {
    if (!widget.enablePlatformServices ||
        (widget.desktop != null && !widget.store.isConfigured)) {
      return;
    }
    _lastRevision = null;
    _onIdentityChanged();
    unawaited(refreshCalendar().catchError((_) {}));
    unawaited(refreshWeatherIfNeeded().catchError((_) {}));
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lastConfigured = widget.store.isConfigured;
    final desktop = widget.desktop;
    if (desktop != null) {
      _destination.value = (main: _MainTab.week, campus: CampusTab.overview);
      desktop.canSwitch = () =>
          mounted &&
          widget.store.isConfigured &&
          !(_navigatorKey.currentState?.canPop() ?? true);
      desktop.showWeek = () => _destination.value = (
        main: _MainTab.week,
        campus: _destination.value.campus,
      );
      desktop.bind(widget.store);
      desktop.showSettings = () => _destination.value = (
        main: _MainTab.settings,
        campus: _destination.value.campus,
      );
      desktop.showElectricity = () => _destination.value = (
        main: _MainTab.campus,
        campus: CampusTab.electricity,
      );
      if (widget.enablePlatformServices) {
        desktop.onMainRestored = () => _checkWindowsUpdate(automatic: true);
      }
      desktop.checkUpdates = () => _checkWindowsUpdate(automatic: false);
      desktop.message = (text) {
        final context = _navigatorKey.currentContext;
        if (context != null) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(text)));
        }
      };
    }
    if (widget.enablePlatformServices) {
      widget.store.addListener(_onIdentityChanged);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_mobile || desktop != null) {
          _updateUsage(
            WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed,
          );
          if (_mobile) unawaited(syncWidgetPalette());
        }
        _refreshPlanner();
        unawaited(_initPlatform());
      });
    }
  }

  static const _launch = MethodChannel('newclass/launch');
  bool get _ios => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
  bool get _mobile =>
      _ios || (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);

  void _checkWindowsUpdate({required bool automatic}) {
    final context = _navigatorKey.currentState?.overlay?.context;
    final updates = widget.windowsUpdate;
    if (context == null ||
        !context.mounted ||
        updates == null ||
        widget.desktop?.mini == true) {
      return;
    }
    unawaited(
      updates.check(
        context,
        automatic: automatic,
        canPresent: () => mounted && widget.desktop?.mini == false,
      ),
    );
  }

  Future<void> _initPlatform() async {
    if (widget.desktop case final desktop?) {
      await desktop.connect();
      if (mounted) {
        _refreshScheduleSilently(reload: false);
        _checkWindowsUpdate(automatic: true);
      }
      return;
    }
    if (!_mobile) return;
    _taskShares.start(_navigatorKey, widget.store);
    try {
      if (_ios) {
        _launch.setMethodCallHandler((call) async {
          if (mounted && call.method == 'open' && call.arguments is String) {
            _applyWidgetUri(Uri.tryParse(call.arguments as String));
          }
        });
        final initial = await _launch.invokeMethod<String>('ready');
        if (mounted && initial != null) _applyWidgetUri(Uri.tryParse(initial));
      } else {
        var receivedClick = false;
        _widgetClickSubscription = widgetClickStream().listen((uri) {
          if (!mounted || uri == null) return;
          receivedClick = true;
          _applyWidgetUri(uri);
        });
        final initial = await initialWidgetLaunch();
        if (!mounted) return;
        if (!receivedClick) _applyWidgetUri(initial);
      }
    } catch (_) {}
    try {
      await initBackgroundRefresh();
    } catch (_) {}
    try {
      await widget.store.reloadCaches(publish: true);
    } catch (_) {}
    if (widget.store.isConfigured) {
      _refreshScheduleSilently(reload: false);
      final context = _navigatorKey.currentState?.overlay?.context;
      if (!_openedFromShortcut &&
          !_taskShares.busy &&
          context != null &&
          context.mounted) {
        await checkAutomaticUpdate(context).catchError((_) {});
      }
    }
  }

  void _armMorningSync() {
    _morningSync?.cancel();
    if (!widget.store.isConfigured || !widget.enablePlatformServices) return;
    _morningSync = Timer(ScheduleWindow.untilMorning(widget.now()), () {
      if (!mounted) return;
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        _refreshScheduleSilently();
      } else if (widget.desktop != null) {
        // The tray remains active without a focused Flutter window.
        _armMorningSync();
        unawaited(
          refreshDailyExams(_academic, clock: widget.now, reload: true),
        );
      }
    });
  }

  void _refreshScheduleSilently({bool reload = true}) {
    if (!widget.enablePlatformServices ||
        (!_mobile && widget.desktop == null) ||
        !widget.store.isConfigured) {
      return;
    }
    _armMorningSync();
    unawaited(
      (reload ? widget.store.reloadCaches() : Future<void>.value())
          .then((_) => widget.scheduleService.maybeDailySilentSync())
          .then((saved) {
            if (mounted &&
                widget.desktop != null &&
                widget.scheduleService.needsVerification &&
                !widget.desktop!.mini &&
                _verificationNotice != widget.store.revision) {
              _verificationNotice = widget.store.revision;
              widget.desktop!.message('教务会话已失效，请点击同步课表并输入验证码。当前仍显示本地课表。');
            }
            if (saved) _verificationNotice = null;
            return saved;
          })
          .catchError((_) => false)
          .then((_) async {
            if (mounted && widget.store.isConfigured) {
              await refreshDailyExams(
                _academic,
                clock: widget.now,
                reload: reload,
              );
            }
          }),
    );
  }

  bool _usageNoticeQueued = false;

  void _updateUsage(bool visible) {
    final tracker = widget.usage;
    if (tracker == null) return;
    tracker.foreground(visible);
    if (!visible || _usageNoticeQueued || !tracker.needsNotice) return;
    final context = _navigatorKey.currentState?.overlay?.context;
    if (context == null || !context.mounted) return;
    _usageNoticeQueued = true;
    showUsageNotice(ScaffoldMessenger.of(context), tracker);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if ((_mobile || widget.desktop != null) && widget.enablePlatformServices) {
      _updateUsage(state == AppLifecycleState.resumed);
    }
    if (state == AppLifecycleState.resumed) {
      _refreshPlanner();
      _refreshScheduleSilently();
    }
  }

  void _applyWidgetUri(Uri? uri) {
    if (uri?.scheme != 'newclass') return;
    _openedFromShortcut = true;
    final previous = _destination.value;
    _destination.value = switch (uri!.host) {
      'electricity' => (main: _MainTab.campus, campus: CampusTab.electricity),
      'schedule' || 'cat' => (main: _MainTab.today, campus: previous.campus),
      'identity' => (main: _MainTab.campus, campus: CampusTab.identity),
      'study' => (main: _MainTab.study, campus: previous.campus),
      'week' => (main: _MainTab.week, campus: previous.campus),
      'pickup' => (main: _MainTab.campus, campus: CampusTab.pickup),
      'settings' ||
      'update' => (main: _MainTab.settings, campus: previous.campus),
      _ => previous,
    };
    if (!widget.store.isConfigured) return;
    if (const {
      'calendar',
      'changes',
      'tasks',
      'update',
      'cat',
    }.contains(uri.host)) {
      unawaited(_openPlanner(uri.host));
    }
  }

  Future<void> _openPlanner(String host) async {
    await widget.store.reloadCaches();
    final navigator = _navigatorKey.currentState;
    if (!mounted || navigator == null || !widget.store.isConfigured) return;
    final overlay = navigator.overlay;
    if (host == 'update') {
      if (overlay != null) await openUpdateCenter(overlay.context);
      return;
    }
    await navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => switch (host) {
          'calendar' => const CalendarPage(),
          'changes' => const ChangesPage(),
          'cat' => const CatProfilePage(),
          _ => const TasksPage(),
        },
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _morningSync?.cancel();
    widget.store.removeListener(_onIdentityChanged);
    _taskShares.dispose();
    widget.usage?.foreground(false);
    _widgetClickSubscription?.cancel();
    if (_ios && widget.enablePlatformServices) {
      _launch.setMethodCallHandler(null);
    }
    widget.desktop?.dispose();
    widget.windowsUpdate?.dispose();
    _academic.dispose();
    _destination.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        if (widget.windowsUpdate != null)
          ChangeNotifierProvider<WindowsUpdate>.value(
            value: widget.windowsUpdate!,
          ),
        if (widget.desktop != null)
          ChangeNotifierProvider<DesktopController>.value(
            value: widget.desktop!,
          ),
        if ((_mobile || widget.desktop != null) && widget.usage != null)
          ChangeNotifierProvider<UsageTracker>.value(value: widget.usage!),
        ChangeNotifierProvider<SettingsStore>.value(value: widget.store),
        Provider<ElectricityService>.value(value: widget.electricityService),
        ChangeNotifierProvider<AcademicService>.value(value: _academic),
        Provider<ScheduleService>.value(value: widget.scheduleService),
        Provider<WidgetPublisher>.value(value: widget.widgets),
      ],
      child: ValueListenableBuilder<String>(
        valueListenable: appPalette,
        builder: (_, palette, _) => MaterialApp(
          title: 'newclass',
          debugShowCheckedModeBanner: false,
          navigatorKey: _navigatorKey,
          theme: widget.desktop == null
              ? AppTheme.light(palette)
              : _desktopTheme(AppTheme.light(palette)),
          darkTheme: widget.desktop == null
              ? AppTheme.dark(palette)
              : _desktopTheme(AppTheme.dark(palette)),
          themeMode: ThemeMode.system,
          locale: const Locale('zh', 'CN'),
          supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: _RootGate(destination: _destination, now: widget.now),
        ),
      ),
    );
  }
}

class _RootGate extends StatelessWidget {
  const _RootGate({required this.destination, required this.now});

  final DateTime Function() now;

  final ValueNotifier<_Destination> destination;

  @override
  Widget build(BuildContext context) {
    return Selector<SettingsStore, bool>(
      selector: (_, store) => store.isConfigured,
      builder: (context, configured, _) {
        return AnimatedSwitcher(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 350),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          child: configured
              ? _MainShell(
                  key: const ValueKey('main'),
                  destination: destination,
                  now: now,
                )
              : const SetupScreen(key: ValueKey('setup')),
        );
      },
    );
  }
}
