import 'dart:convert';
import 'dart:math' as math;

import 'package:campus_bridge/campus_bridge.dart';
import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/storage/settings_store.dart';
import '../calendar/calendar_data.dart';
import '../calendar/calendar_store.dart';
import '../tasks/task_model.dart';
import '../weather/weather_service.dart';
import 'campus_cat.dart';

String _hash(String text) => sha256.convert(utf8.encode(text)).toString();
String catProfileKey(String account) => 'cat.v1.${_hash(account.trim())}';

const _maxName = 12;
bool _validName(String text) =>
    text.trim().isNotEmpty &&
    text.characters.length <= _maxName &&
    !text.contains(RegExp(r'[\x00-\x1f\x7f]'));

@immutable
class CatProfile {
  const CatProfile._({
    this.enabled = true,
    this.nickname = '小橘',
    this.role = CatRole.ginger,
    this.rewarded = const {},
  });

  final bool enabled;
  final String nickname;
  final CatRole role;
  final Set<String> rewarded;
  int get fish => rewarded.length;

  factory CatProfile.fromJson(Map<String, dynamic> json) {
    final nickname = json['nickname'] as String;
    final role = CatRole.values.byName(json['role'] as String);
    final ids = Set<String>.unmodifiable(
      (json['rewarded'] as List).cast<String>(),
    );
    final digest = RegExp(r'^[0-9a-f]{64}$');
    if (!_validName(nickname) ||
        ids.length < role.cost ||
        !ids.every(digest.hasMatch)) {
      throw const FormatException('猫咪档案无效');
    }
    return CatProfile._(
      enabled: json['enabled'] as bool,
      nickname: nickname,
      role: role,
      rewarded: ids,
    );
  }

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'nickname': nickname,
    'role': role.name,
    'rewarded': rewarded.toList(),
  };

  CatProfile _copy({
    bool? enabled,
    String? nickname,
    CatRole? role,
    String? reward,
  }) => CatProfile._(
    enabled: enabled ?? this.enabled,
    nickname: nickname ?? this.nickname,
    role: role ?? this.role,
    rewarded: reward == null
        ? rewarded
        : Set.unmodifiable({...rewarded, reward}),
  );
}

CatProfile _read(SharedPreferences prefs, String key) {
  final raw = prefs.getString(key);
  return raw == null
      ? const CatProfile._()
      : CatProfile.fromJson(jsonDecode(raw));
}

final _changes = ValueNotifier(0);
void refreshCatProfile() => _changes.value++;

typedef _Owner = ({String account, int revision});
_Owner? _owner(SettingsStore settings) => settings.isConfigured
    ? (account: settings.account.trim(), revision: settings.revision)
    : null;

Future<void> _update(
  SettingsStore settings,
  _Owner owner,
  CatProfile Function(CatProfile) change,
) => withCacheLock(() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  if (_owner(settings) != owner ||
      (prefs.getInt('settings.identity_revision') ?? 0) != owner.revision) {
    throw StateError('账号已变化');
  }
  final key = catProfileKey(owner.account);
  final before = _read(prefs, key);
  final after = change(before);
  if (identical(before, after)) return;
  if (!await prefs.setString(key, jsonEncode(after))) throw StateError('保存失败');
  _changes.value++;
});

/// Call after the task write releases withCacheLock. For a weekly series pass
/// the detached occurrence (before completion), so reopening keeps its ID.
Future<void> rewardTask(SettingsStore settings, TaskItem original) async {
  final owner = _owner(settings);
  if (owner == null || original.done) return;
  final token = _hash(
    jsonEncode([
      original.id,
      if (original.weekly) original.due.millisecondsSinceEpoch,
    ]),
  );
  try {
    await _update(
      settings,
      owner,
      (profile) => !profile.enabled || profile.rewarded.contains(token)
          ? profile
          : profile._copy(reward: token),
    );
  } catch (_) {
    // Never undo a saved task or overwrite an unreadable reward ledger.
  }
}

CatWeather? _weather(SharedPreferences prefs, DateTime now) {
  try {
    var forecast = WeatherService.shared.forecastAt(now);
    if (forecast == null || !forecast.freshAt(now)) {
      final raw = prefs.getString(WeatherService.cacheKey);
      if (raw == null) return null;
      final cache = jsonDecode(raw);
      forecast = CampusForecast.parse(
        cache['data'],
        DateTime.parse(cache['fetchedAt']),
      );
      if (!forecast.freshAt(now)) return null;
    }
    return switch (forecast.sky) {
      Sky.rain ||
      Sky.heavyRain ||
      Sky.drizzle ||
      Sky.storm ||
      Sky.showers => CatWeather.umbrella,
      Sky.snow || Sky.freezingRain => CatWeather.scarf,
      _ when forecast.temperature <= 5 => CatWeather.scarf,
      _ when forecast.temperature >= 30 => CatWeather.fan,
      _ => null,
    };
  } catch (_) {
    return null;
  }
}

final _schoolYear = CalendarYear.read(builtInYear);
CatFestival? _festival(SharedPreferences prefs, DateTime now) {
  Iterable<CalendarYear> years = [_schoolYear];
  try {
    final feed = prefs.getString(CalendarStore.cacheKey);
    if (feed != null) {
      final cached = CalendarFeed.decode(feed).years;
      years = [
        ...cached,
        if (!cached.any((year) => year.year == _schoolYear.year)) _schoolYear,
      ];
    }
  } catch (_) {
    // Keep using the bundled school dates.
  }
  for (final event in years.expand((year) => year.events)) {
    if (event.kind != EventKind.holiday || !event.active(now)) continue;
    return switch (event.title) {
      '中秋节' => CatFestival.moon,
      '端午节' => CatFestival.leaf,
      '清明节' => null,
      _ => CatFestival.ribbon,
    };
  }
  return switch ((now.month, now.day)) {
    (1, 1) || (5, 1) || (10, 1) => CatFestival.ribbon,
    _ => null,
  };
}

class CatEntry extends StatelessWidget {
  const CatEntry(
    this.scene, {
    super.key,
    this.now,
    this.active = true,
    this.size = 62,
  });
  final CatScene scene;
  final DateTime? now;
  final bool active;
  final double size;

  @override
  Widget build(BuildContext context) => _CatView(entry: this);
}

class CatProfilePage extends StatelessWidget {
  const CatProfilePage({super.key, this.now});
  final DateTime? now;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('猫咪小屋')),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: _CatView(now: now),
        ),
      ),
    ),
  );
}

class _CatView extends StatefulWidget {
  const _CatView({this.entry, this.now});
  final CatEntry? entry;
  final DateTime? now;

  @override
  State<_CatView> createState() => _CatViewState();
}

class _CatViewState extends State<_CatView> {
  late final prefs = SharedPreferences.getInstance();
  final updates = Listenable.merge([_changes, WeatherService.shared]);

  @override
  Widget build(BuildContext context) {
    final owner = _owner(context.watch<SettingsStore>());
    final entry = widget.entry;
    Widget unavailable(String message) =>
        entry == null ? Text(message) : const SizedBox.shrink();
    if (owner == null) return unavailable('请先完成账号设置');
    final key = catProfileKey(owner.account);
    return FutureBuilder(
      future: prefs,
      builder: (context, snapshot) {
        if (snapshot.hasError) return unavailable('无法读取猫咪档案');
        final store = snapshot.data;
        if (store == null) return const SizedBox.shrink();
        return ListenableBuilder(
          listenable: updates,
          builder: (context, _) {
            final CatProfile profile;
            try {
              profile = _read(store, key);
            } catch (_) {
              return unavailable('无法读取猫咪档案，已保留原数据');
            }
            if (!profile.enabled && entry != null) {
              return const SizedBox.shrink();
            }
            final now = entry?.now ?? widget.now ?? DateTime.now();
            final weather = profile.enabled ? _weather(store, now) : null;
            final festival = profile.enabled ? _festival(store, now) : null;
            if (entry == null) {
              return _ProfileBody(
                key: ValueKey(owner),
                owner: owner,
                profile: profile,
                weather: weather,
                festival: festival,
              );
            }
            return Semantics(
              key: ValueKey(owner),
              button: true,
              label: '${profile.nickname}，打开猫咪小屋',
              child: InkResponse(
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => CatProfilePage(now: now),
                  ),
                ),
                child: SizedBox.square(
                  dimension: math.max(48, entry.size),
                  child: Center(
                    child: CampusCat(
                      entry.scene,
                      size: entry.size,
                      active: entry.active,
                      role: profile.role,
                      weather: weather,
                      festival: festival,
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _ProfileBody extends StatefulWidget {
  const _ProfileBody({
    super.key,
    required this.owner,
    required this.profile,
    required this.weather,
    required this.festival,
  });
  final _Owner owner;
  final CatProfile profile;
  final CatWeather? weather;
  final CatFestival? festival;

  @override
  State<_ProfileBody> createState() => _ProfileBodyState();
}

class _ProfileBodyState extends State<_ProfileBody> {
  int pets = 0;
  bool saving = false;

  Future<void> _save(CatProfile Function(CatProfile) change) async {
    if (saving) return;
    setState(() => saving = true);
    try {
      await _update(context.read<SettingsStore>(), widget.owner, change);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('保存失败，请重试')));
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> _rename() async {
    var name = widget.profile.nickname;
    final owner = widget.owner;
    final result = await showDialog<String>(
      context: context,
      builder: (context) {
        if (_owner(context.watch<SettingsStore>()) != owner) {
          return AlertDialog(
            content: const Text('账号已变化，请重新编辑'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('关闭'),
              ),
            ],
          );
        }
        return StatefulBuilder(
          builder: (context, refresh) => AlertDialog(
            scrollable: true,
            title: const Text('猫咪昵称'),
            content: TextFormField(
              initialValue: name,
              autofocus: true,
              maxLength: _maxName,
              decoration: const InputDecoration(labelText: '昵称'),
              onChanged: (value) => refresh(() => name = value.trim()),
              onFieldSubmitted: (_) {
                if (_validName(name)) Navigator.pop(context, name);
              },
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: _validName(name)
                    ? () => Navigator.pop(context, name)
                    : null,
                child: const Text('保存'),
              ),
            ],
          ),
        );
      },
    );
    if (result != null && mounted) {
      await _save((profile) => profile._copy(nickname: result));
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = widget.profile;
    final colors = Theme.of(context).colorScheme;
    final motion =
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled;
    final cat = CampusCat(
      CatScene.bag,
      size: 144,
      role: profile.role,
      weather: widget.weather,
      festival: widget.festival,
      petted: pets.isOdd,
    );
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        SwitchListTile(
          title: const Text('开启猫咪养成'),
          subtitle: const Text('关闭后隐藏今日入口，暂停互动和奖励，保留已有进度。'),
          value: profile.enabled,
          onChanged: saving
              ? null
              : (value) => _save((profile) => profile._copy(enabled: value)),
        ),
        if (profile.enabled) ...[
          Card(
            color: colors.primaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  TextButton.icon(
                    onPressed: saving ? null : _rename,
                    style: TextButton.styleFrom(
                      foregroundColor: colors.onPrimaryContainer,
                    ),
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: Text(profile.nickname, textAlign: TextAlign.center),
                  ),
                  Semantics(
                    button: true,
                    label: '摸摸${profile.nickname}',
                    child: InkResponse(
                      onTap: () => setState(() => pets++),
                      child: !motion || pets == 0
                          ? cat
                          : TweenAnimationBuilder<double>(
                              key: ValueKey(pets),
                              tween: Tween(begin: 0, end: 1),
                              duration: const Duration(milliseconds: 420),
                              builder: (context, t, child) =>
                                  Transform.translate(
                                    offset: Offset(
                                      0,
                                      -10 * math.sin(math.pi * t),
                                    ),
                                    child: Transform.rotate(
                                      angle: .1 * math.sin(2 * math.pi * t),
                                      child: child,
                                    ),
                                  ),
                              child: cat,
                            ),
                    ),
                  ),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      pets == 0
                          ? '点点猫咪，摸摸头'
                          : pets.isOdd
                          ? '呼噜噜，好舒服'
                          : '喵，再摸一下吧',
                      style: TextStyle(color: colors.onPrimaryContainer),
                      textAlign: TextAlign.center,
                    ),
                  ),
                  if (widget.weather != null || widget.festival != null)
                    Text(
                      [
                        ?widget.weather?.label,
                        ?widget.festival?.label,
                      ].join(' · '),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: colors.onPrimaryContainer),
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '小鱼干 × ${profile.fish}',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 6),
                const Text('每完成一项作业或待办得 1 条，每周任务每期可领一次。累计解锁角色，切换不消耗小鱼干。'),
              ],
            ),
          ),
          for (final role in CatRole.values)
            ListTile(
              leading: ExcludeSemantics(
                child: CampusCat(
                  CatScene.bag,
                  size: 48,
                  role: role,
                  active: false,
                ),
              ),
              title: Text(role.label),
              selected: role == profile.role,
              subtitle: Text(
                role == profile.role
                    ? '使用中'
                    : profile.fish >= role.cost
                    ? '点击切换'
                    : '还差 ${role.cost - profile.fish} 条小鱼干',
              ),
              trailing: Icon(
                role == profile.role
                    ? Icons.check_circle
                    : profile.fish >= role.cost
                    ? Icons.chevron_right
                    : Icons.lock_outline,
              ),
              enabled: !saving && profile.fish >= role.cost,
              onTap: role == profile.role
                  ? null
                  : () => _save(
                      (p) => p.fish >= role.cost ? p._copy(role: role) : p,
                    ),
            ),
        ],
      ],
    );
  }
}
