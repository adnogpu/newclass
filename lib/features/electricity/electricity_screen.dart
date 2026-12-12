import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/models/room_ref.dart';
import '../../core/ui/app_ui.dart';
import '../../core/storage/settings_store.dart';
import '../../data/electricity_api.dart';
import '../../data/electricity_service.dart';
import 'widgets/electricity_summary_card.dart';

class ElectricityScreen extends StatefulWidget {
  const ElectricityScreen({super.key});

  @override
  State<ElectricityScreen> createState() => _ElectricityScreenState();
}

class _ElectricityScreenState extends State<ElectricityScreen>
    with WidgetsBindingObserver {
  late final SettingsStore _store;
  late final ElectricityService _service;
  bool _loading = false;
  bool _refreshPending = false;
  String? _error;
  late String _lastRoomNo;

  @override
  void initState() {
    super.initState();
    _store = context.read<SettingsStore>();
    _service = context.read<ElectricityService>();
    _lastRoomNo = _store.roomNo;
    _store.addListener(_onStoreChanged);
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _refresh();
    });
  }

  void _onStoreChanged() {
    if (!mounted) return;
    if (_store.roomNo != _lastRoomNo) {
      _lastRoomNo = _store.roomNo;
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _refresh();
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      _refresh();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _store.removeListener(_onStoreChanged);
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_loading) {
      _refreshPending = true;
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await _service.refresh();
    } on AmbiguousRoomException catch (error) {
      await _chooseBuilding(error);
    } on ElectricityNetworkException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on ElectricityException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = '查询失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _loading = false);
      if (_refreshPending && mounted) {
        _refreshPending = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _refresh();
        });
      }
    }
  }

  Future<void> _chooseBuilding(AmbiguousRoomException error) async {
    if (!mounted) return;
    final selected = await showModalBottomSheet<RoomRef>(
      context: context,
      builder: (sheetContext) {
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    '选择楼栋',
                    style: Theme.of(sheetContext).textTheme.titleLarge,
                  ),
                ),
                const SizedBox(height: 8),
                for (final room in error.candidates)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                    title: Text(room.buildName),
                    subtitle: Text(
                      [
                        room.floorName,
                        room.roomName,
                      ].where((part) => part.isNotEmpty).join(' · '),
                    ),
                    leading: CircleAvatar(
                      backgroundColor: Theme.of(sheetContext)
                          .colorScheme
                          .primaryContainer,
                      child: const Icon(Icons.apartment_rounded),
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => Navigator.of(sheetContext).pop(room),
                  ),
              ],
            ),
          ),
        );
      },
    );
    if (selected == null || !mounted) return;
    try {
      await _service.selectRoom(selected);
    } on ElectricityException catch (error) {
      if (mounted) setState(() => _error = error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final balance = _store.balance;
    final fetchedAt = balance?.fetchedAt.toLocal();
    final timeFormat = DateUtils.isSameDay(fetchedAt, DateTime.now())
        ? 'HH:mm'
        : 'yyyy-MM-dd HH:mm';

    return Material(
      color: scheme.surface,
      child: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
            children: [
              PageHeader(
                title: '寝室电费',
                actions: [
                  IconButton(
                    tooltip: '刷新',
                    color: scheme.primary,
                    onPressed: _loading ? null : _refresh,
                    icon: _loading
                        ? const SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              ElectricitySummaryCard(
                balance: balance,
                room: balance?.room ?? _store.resolvedRoom,
                roomLabel: _store.roomNo.isEmpty
                    ? '未设置房间'
                    : '房间 ${_store.roomNo}',
                updatedLabel: fetchedAt == null
                    ? ''
                    : '${_error != null || _loading ? '上次记录' : '更新于'} ${DateFormat(timeFormat).format(fetchedAt)}',
              ),
              if (_error != null) ...[
                const SizedBox(height: 16),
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
                        style: Theme.of(context).textTheme.bodyMedium
                            ?.copyWith(color: scheme.error),
                      ),
                    ),
                    TextButton(onPressed: _refresh, child: const Text('重试')),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
