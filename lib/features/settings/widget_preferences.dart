import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/widget_bridge.dart';
import '../../core/widgets/widget_data.dart';

const _combined = 'CombinedWidgetProvider';
const _prefix = '${WidgetPublisher.androidPackage}.widget';
const _paletteKey = 'widget_palette';
const _opacityKey = 'widget_opacity';
const _tomorrowKey = 'widget_show_tomorrow';

enum _Palette {
  system('跟随系统', 0xfffffcf3, 0xffffe6b4, 0xff412c20, 0xff994617),
  cream('奶油', 0xfffffcf3, 0xffffe6b4, 0xff412c20, 0xff994617),
  mint('薄荷', 0xfff1fbf6, 0xffc8f0dd, 0xff143b32, 0xff07694f),
  sakura('樱花', 0xfffff6f8, 0xffffd9e3, 0xff492432, 0xff9c305c),
  dark('深色', 0xff31291f, 0xff503923, 0xfffff3df, 0xffffa958);

  const _Palette(this.label, this.paper, this.header, this.ink, this.accent);
  final String label;
  final int paper;
  final int header;
  final int ink;
  final int accent;
}

class WidgetPreferences extends StatefulWidget {
  const WidgetPreferences({super.key});

  @override
  State<WidgetPreferences> createState() => _WidgetPreferencesState();
}

class _WidgetPreferencesState extends State<WidgetPreferences> {
  _Palette _palette = _Palette.system;
  int _opacity = 100;
  bool _tomorrow = true;
  bool _ready = false;

  bool get _android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  void initState() {
    super.initState();
    if (_android) _load();
  }

  Future<void> _load() async {
    try {
      final (name, opacity, tomorrow) = await (
        HomeWidget.getWidgetData<String>(_paletteKey),
        HomeWidget.getWidgetData<int>(_opacityKey),
        HomeWidget.getWidgetData<bool>(_tomorrowKey),
      ).wait;
      if (!mounted) return;
      setState(() {
        _palette = _Palette.values.firstWhere(
          (p) => p.name == name,
          orElse: () => _Palette.system,
        );
        _opacity = (opacity ?? 100).clamp(0, 100);
        _tomorrow = tomorrow ?? true;
        _ready = true;
      });
    } catch (_) {
      // An unavailable widget plugin must not prevent opening Settings.
      if (mounted) setState(() => _ready = true);
    }
  }

  Future<void> _save<T>(String key, T value) async {
    try {
      if (await HomeWidget.saveWidgetData<T>(key, value) != true) {
        throw StateError('无法保存桌面组件设置');
      }
      await Future.wait([
        for (final provider in [
          WidgetPublisher.scheduleProvider,
          WidgetPublisher.electricityProvider,
          _combined,
        ])
          HomeWidget.updateWidget(
            androidName: provider,
            qualifiedAndroidName: '$_prefix.$provider',
          ),
      ]);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('组件设置未能生效，请重试')));
      await _load();
    }
  }

  Future<void> _pin() async {
    final requested = await requestWidgetPin(
      provider: _combined,
      qualifiedProvider: '$_prefix.$_combined',
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          requested
              ? '已请求添加校园综合组件，若未弹窗请检查桌面快捷方式权限'
              : '长按桌面空白处，选择「小部件 → newclass → 校园综合」手动添加',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_android) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final preview =
        _palette == _Palette.system &&
            MediaQuery.platformBrightnessOf(context) == Brightness.dark
        ? _Palette.dark
        : _palette;
    return Material(
      color: scheme.surfaceContainerLowest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: scheme.onSurface.withValues(alpha: 0.10)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('校园综合 · 4×2', style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            _CombinedPreview(
              palette: preview,
              opacity: _opacity,
              tomorrow: _tomorrow,
            ),
            const SizedBox(height: 6),
            FilledButton.tonalIcon(
              onPressed: _pin,
              icon: const Icon(Icons.add_rounded),
              label: const Text('添加校园综合组件'),
            ),
            const Divider(height: 24),
            Text('所有桌面组件的外观', style: theme.textTheme.titleSmall),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              children: [
                for (final p in _Palette.values)
                  ChoiceChip(
                    selected: _palette == p,
                    label: Text(p.label),
                    avatar: p == _Palette.system
                        ? const Icon(Icons.brightness_auto_outlined, size: 18)
                        : CircleAvatar(backgroundColor: Color(p.header)),
                    onSelected: !_ready
                        ? null
                        : (selected) {
                            if (!selected) return;
                            setState(() => _palette = p);
                            _save(_paletteKey, p.name);
                          },
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text('背景透明度 · ${100 - _opacity}%'),
            Slider(
              value: (100 - _opacity).toDouble(),
              max: 100,
              divisions: 20,
              label: '${100 - _opacity}%',
              onChanged: !_ready
                  ? null
                  : (value) {
                      setState(() => _opacity = 100 - value.round());
                    },
              onChangeEnd: (value) => _save(_opacityKey, 100 - value.round()),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('自动切换到明日课表'),
              subtitle: const Text('今天没有剩余课程且明天有课时显示'),
              value: _tomorrow,
              onChanged: !_ready
                  ? null
                  : (value) {
                      setState(() => _tomorrow = value);
                      _save(_tomorrowKey, value);
                    },
            ),
          ],
        ),
      ),
    );
  }
}

class _CombinedPreview extends StatelessWidget {
  const _CombinedPreview({
    required this.palette,
    required this.opacity,
    required this.tomorrow,
  });

  final _Palette palette;
  final int opacity;
  final bool tomorrow;

  @override
  Widget build(BuildContext context) {
    final paper = Color(palette.paper).withValues(alpha: opacity / 100);
    final header = Color(palette.header).withValues(alpha: opacity / 100);
    final accent = Color(palette.accent);
    final ink = Color(palette.ink);
    final dark = palette == _Palette.dark;
    Widget panel(List<Widget> children) => Material(
      color: paper,
      borderRadius: BorderRadius.circular(22),
      clipBehavior: Clip.antiAlias,
      child: DefaultTextStyle(
        style: TextStyle(color: ink, fontSize: 12, height: 1.25),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
    const bold = TextStyle(fontWeight: FontWeight.bold, fontSize: 15);
    return Semantics(
      label: '校园综合组件示例，${palette.label}配色，背景透明度 ${100 - opacity}%',
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: dark
                ? const [Color(0xff304355), Color(0xff625167)]
                : const [Color(0xffb4d4dc), Color(0xffead5c5)],
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: FittedBox(
            child: MediaQuery.withNoTextScaling(
              child: SizedBox(
                width: 322,
                height: 138,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      flex: 11,
                      child: panel([
                        Container(
                          color: header,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      tomorrow ? '明日课表' : '今日课表',
                                      style: bold,
                                    ),
                                    Text(
                                      tomorrow ? '周二 · 共 2 节' : '周一 · 余 1 节',
                                    ),
                                  ],
                                ),
                              ),
                              Icon(Icons.menu_book_rounded, color: accent),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 5, 10, 4),
                          child: Text(
                            tomorrow ? '距上课 10:34:12' : '距下课 24:12',
                            style: TextStyle(color: accent),
                          ),
                        ),
                        Container(
                          margin: const EdgeInsets.symmetric(horizontal: 9),
                          padding: const EdgeInsets.all(4),
                          color: tomorrow ? null : header,
                          child: Row(
                            children: [
                              Text(tomorrow ? '08:00\n09:40' : '14:00\n15:40'),
                              Container(
                                width: 3,
                                height: 25,
                                margin: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                ),
                                color: accent,
                              ),
                              const Flexible(
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text('高等数学\n教学楼 302'),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Padding(
                          padding: EdgeInsets.fromLTRB(12, 4, 0, 0),
                          child: Text('12:10 同步'),
                        ),
                      ]),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      flex: 9,
                      child: panel([
                        Padding(
                          padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
                          child: Row(
                            children: [
                              Icon(Icons.bolt_rounded, color: accent, size: 18),
                              const Text('宿舍电量', style: bold),
                              const Spacer(),
                              Icon(
                                Icons.refresh_rounded,
                                size: 16,
                                color: accent,
                              ),
                            ],
                          ),
                        ),
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 12),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text.rich(
                              TextSpan(
                                children: [
                                  TextSpan(
                                    text: '38.62 ',
                                    style: TextStyle(
                                      fontSize: 31,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  TextSpan(text: '度'),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const Padding(
                          padding: EdgeInsets.fromLTRB(12, 2, 0, 5),
                          child: Text('12:10 查询'),
                        ),
                        const Padding(
                          padding: EdgeInsets.only(left: 12),
                          child: Text('学生公寓\n3 楼 · 305'),
                        ),
                      ]),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
