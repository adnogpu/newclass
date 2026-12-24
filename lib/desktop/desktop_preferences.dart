import 'package:material_ui/material_ui.dart';

import '../core/ui/app_ui.dart';
import 'desktop_controller.dart';
import '../theme/palette.dart';

class DesktopPreferences extends StatelessWidget {
  const DesktopPreferences({super.key, this.wide = false});

  final bool wide;

  Widget _choice<T>(
    String label,
    T value,
    Map<T, String> choices,
    ValueChanged<T> onChanged,
  ) => ListTile(
    title: Text(label),
    trailing: DropdownButton<T>(
      value: value,
      items: [
        for (final option in choices.entries)
          DropdownMenuItem(value: option.key, child: Text(option.value)),
      ],
      onChanged: (v) {
        if (v != null) onChanged(v);
      },
    ),
  );

  @override
  Widget build(BuildContext context) {
    final desktop = DesktopController.maybeOf(context)!;
    final colors = Theme.of(context).colorScheme;
    Widget badge(IconData icon) => IconBadge(
      icon: icon,
      size: 38,
      radius: 12,
      color: colors.primary,
      background: colors.primary.withValues(alpha: .1),
    );
    return ListenableBuilder(
      listenable: desktop,
      builder: (context, _) => Card(
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            ListTile(
              leading: wide
                  ? badge(Icons.picture_in_picture_alt_rounded)
                  : const Icon(Icons.picture_in_picture_alt_rounded),
              minTileHeight: wide ? 64 : null,
              title: const Text('迷你课表'),
              trailing: const Icon(Icons.open_in_new_rounded),
              onTap: desktop.busy ? null : desktop.toggleMini,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final layout in MiniLayout.values)
                    ChoiceChip(
                      label: Text(layout.label),
                      avatar: Icon(layout.icon, size: 16),
                      showCheckmark: false,
                      selected: desktop.layout == layout,
                      onSelected: desktop.busy
                          ? null
                          : (_) => desktop.chooseLayout(layout),
                    ),
                ],
              ),
            ),
            ExpansionTile(
              title: const Text('小窗外观与行为'),
              subtitle: Text(
                '${(desktop.opacity * 100).round()}% 不透明度 · ${(desktop.scale * 100).round()}% 字号',
              ),
              children: [
                _choice<double>('小窗字号', desktop.scale, {
                  for (final value in {.85, 1.0, 1.15, 1.3, desktop.scale})
                    value: '${(value * 100).round()}%',
                }, desktop.resizeText),
                _choice<String>(
                  '独立主题',
                  AppPalette.lookup(desktop.palette)?.name ?? '',
                  {
                    '': '跟随主窗口',
                    for (final palette in AppPalette.values)
                      palette.name: palette.label,
                  },
                  desktop.setPalette,
                ),
                _choice<double>('不透明度', desktop.opacity, {
                  for (final value in {
                    .4,
                    .55,
                    .7,
                    .8,
                    .9,
                    1.0,
                    desktop.opacity,
                  })
                    value: '${(value * 100).round()}%',
                }, desktop.setOpacity),
                _choice<int>('圆角', desktop.radius, {
                  for (final value in {0, 8, 12, 16, 20, 24, desktop.radius})
                    value: '$value px',
                }, desktop.setRadius),
                for (final option in MiniOption.values)
                  SwitchListTile(
                    title: Text(option.label),
                    subtitle: switch (option) {
                      MiniOption.embed => const Text('保持在其他普通窗口下方，开启后取消置顶'),
                      MiniOption.blur => const Text(
                        '需要 Windows 11 22H2 或更高版本，效果取决于系统和显卡',
                      ),
                      _ => null,
                    },
                    value: desktop.options[option]!,
                    onChanged: desktop.busy
                        ? null
                        : (value) => desktop.setOption(option, value),
                  ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: Text(
                    '从小窗的更多菜单可开启鼠标穿透，右键托盘图标恢复。按 Ctrl + Alt + N 唤回主窗口。',
                  ),
                ),
              ],
            ),
            if (wide) const Divider(height: 1, indent: 16, endIndent: 16),
            SwitchListTile(
              title: const Text('关闭窗口时留在系统托盘'),
              subtitle: const Text('右键托盘图标可彻底退出'),
              value: desktop.closeToTray,
              onChanged: desktop.busy
                  ? null
                  : (value) => desktop.configure(tray: value),
            ),
            SwitchListTile(
              title: const Text('登录 Windows 时启动'),
              value: desktop.startup,
              onChanged: desktop.busy
                  ? null
                  : (value) => desktop.configure(launch: value),
            ),
            if (desktop.startup)
              SwitchListTile(
                title: const Text('开机时使用迷你课表'),
                value: desktop.startupMini,
                onChanged: desktop.busy
                    ? null
                    : (value) => desktop.configure(small: value),
              ),
          ],
        ),
      ),
    );
  }
}
