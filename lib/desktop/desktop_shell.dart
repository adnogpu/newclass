part of '../app.dart';

ThemeData _desktopTheme(ThemeData base) {
  final c = base.colorScheme;
  final dark = base.brightness == Brightness.dark;
  final surface = Color.alphaBlend(
    c.primary.withValues(alpha: dark ? .03 : .015),
    c.surface,
  );
  final line = c.outlineVariant.withValues(alpha: dark ? .55 : .8);
  return base.copyWith(
    scaffoldBackgroundColor: surface,
    dividerTheme: base.dividerTheme.copyWith(color: line),
    cardTheme: base.cardTheme.copyWith(
      color: c.surfaceContainerLowest,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: line),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
    splashFactory: NoSplash.splashFactory,
  );
}

class _DesktopSidebar extends StatelessWidget {
  const _DesktopSidebar({
    required this.current,
    required this.select,
    required this.expanded,
  });
  final _MainTab current;
  final ValueChanged<_MainTab> select;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final desktop = DesktopController.maybeOf(context)!;
    final duration = desktopDuration(context);
    final row =
        MediaQuery.textScalerOf(context).scale(15).clamp(15.0, 32.0) + 35;
    final items = _MainShellState._items;
    Widget item(_MainTab tab) {
      final selected = current == tab;
      final entry = items[tab]!;
      final label = switch (tab) {
        _MainTab.today => '今日',
        _MainTab.week => '周课表',
        _ => entry.label,
      };
      return SizedBox(
        height: row,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Semantics(
            selected: selected,
            button: true,
            child: Tooltip(
              message: expanded ? '' : label,
              child: InkWell(
                key: ValueKey('main-${tab.name}'),
                borderRadius: BorderRadius.circular(11),
                onTap: () => select(tab),
                child: TweenAnimationBuilder<Color?>(
                  tween: ColorTween(
                    end: selected ? c.primary : c.onSurfaceVariant,
                  ),
                  duration: duration,
                  builder: (_, color, _) => Row(
                    mainAxisAlignment: expanded
                        ? MainAxisAlignment.start
                        : MainAxisAlignment.center,
                    children: [
                      if (expanded) const SizedBox(width: 15),
                      Icon(
                        selected ? entry.active : entry.icon,
                        size: 20,
                        color: color,
                      ),
                      if (expanded) ...[
                        const SizedBox(width: 13),
                        Flexible(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: color,
                              fontSize: 14,
                              fontWeight: selected
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      width: expanded ? 176 : 72,
      decoration: BoxDecoration(
        color: c.surfaceContainerLowest,
        border: Border(
          right: BorderSide(color: c.outlineVariant.withValues(alpha: .65)),
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: LayoutBuilder(
          builder: (context, bounds) => SingleChildScrollView(
            primary: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: bounds.maxHeight),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 16,
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      children: [
                        SizedBox(
                          height: 46,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: Image.asset(
                                  'assets/desktop_icon.png',
                                  width: 34,
                                  height: 34,
                                  cacheWidth: 102,
                                ),
                              ),
                              if (expanded) ...[
                                const SizedBox(width: 9),
                                Flexible(
                                  child: Text(
                                    'NewClass',
                                    maxLines: 1,
                                    style: TextStyle(
                                      color: c.onSurface,
                                      fontSize: 18,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: -.5,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 30),
                        Stack(
                          children: [
                            AnimatedPositioned(
                              key: const ValueKey('desktop-selection'),
                              duration: duration,
                              curve: Curves.easeOutCubic,
                              left: 0,
                              right: 0,
                              top: current.index.clamp(0, 3) * row + 3,
                              height: row - 6,
                              child: AnimatedOpacity(
                                duration: desktopDuration(context, 145),
                                opacity: current == _MainTab.settings ? 0 : 1,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: c.primaryContainer,
                                    borderRadius: BorderRadius.circular(11),
                                  ),
                                ),
                              ),
                            ),
                            Material(
                              type: MaterialType.transparency,
                              child: Column(
                                children: [
                                  for (final tab in _MainTab.values.take(4))
                                    item(tab),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    Column(
                      children: [
                        const SizedBox(height: 16),
                        if (expanded)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 3),
                            child: OutlinedButton.icon(
                              onPressed: desktop.toggleMini,
                              style: OutlinedButton.styleFrom(
                                side: BorderSide(color: c.outlineVariant),
                                minimumSize: const Size.fromHeight(42),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                              ),
                              icon: const Icon(
                                Icons.picture_in_picture_alt_rounded,
                                size: 17,
                              ),
                              label: const Text('迷你课表'),
                            ),
                          )
                        else
                          IconButton(
                            tooltip: '迷你课表',
                            onPressed: desktop.toggleMini,
                            icon: const Icon(
                              Icons.picture_in_picture_alt_rounded,
                              size: 20,
                            ),
                          ),
                        const SizedBox(height: 14),
                        const Divider(height: 1),
                        const SizedBox(height: 10),
                        AnimatedContainer(
                          duration: duration,
                          decoration: BoxDecoration(
                            color: current == _MainTab.settings
                                ? c.primaryContainer
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: item(_MainTab.settings),
                        ),
                      ],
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
