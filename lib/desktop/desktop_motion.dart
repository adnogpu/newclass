import 'package:material_ui/material_ui.dart';

Duration desktopDuration(BuildContext context, [int ms = 240]) =>
    MediaQuery.disableAnimationsOf(context)
    ? Duration.zero
    : Duration(milliseconds: ms);

// Keep the outgoing view alive just long enough to paint the overlap. Reversing
// from the current value also handles selecting a tab again mid-transition.
class DesktopPane extends StatefulWidget {
  const DesktopPane({
    super.key,
    required this.active,
    required this.child,
    this.keepAlive = true,
  });
  final bool active;
  final bool keepAlive;
  final Widget child;

  @override
  State<DesktopPane> createState() => _DesktopPaneState();
}

class _DesktopPaneState extends State<DesktopPane>
    with SingleTickerProviderStateMixin {
  late final AnimationController _motion;
  late bool _visited;

  @override
  void initState() {
    super.initState();
    _visited = widget.active;
    _motion = AnimationController(vsync: this, value: widget.active ? 1 : 0);
  }

  bool _reduce = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduce = MediaQuery.disableAnimationsOf(context);
    if (_reduce) _motion.value = widget.active ? 1 : 0;
  }

  @override
  void didUpdateWidget(DesktopPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active == widget.active) return;
    if (widget.active) _visited = true;
    if (_reduce) {
      _motion.value = widget.active ? 1 : 0;
    } else {
      _motion.animateTo(
        widget.active ? 1 : 0,
        duration: Duration(milliseconds: widget.active ? 245 : 145),
        curve: widget.active ? Curves.easeOutCubic : Curves.easeInOut,
      );
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_visited) return const SizedBox.shrink();
    return AnimatedBuilder(
      animation: _motion,
      child: RepaintBoundary(child: widget.child),
      builder: (context, child) {
        final hidden = !widget.active && _motion.value == 0;
        if (hidden && !widget.keepAlive) return const SizedBox.shrink();
        return Offstage(
          offstage: hidden,
          child: TickerMode(
            enabled: !hidden,
            child: IgnorePointer(
              ignoring: !widget.active,
              child: ExcludeFocus(
                excluding: !widget.active,
                child: ExcludeSemantics(
                  excluding: !widget.active,
                  child: FadeTransition(
                    opacity: _motion,
                    child: Transform.translate(
                      offset: Offset(0, (1 - _motion.value) * 10),
                      child: child,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

// Change just the requested element, preserving its scroll controllers and keys.
class DesktopReveal extends StatefulWidget {
  const DesktopReveal({
    super.key,
    required this.value,
    required this.child,
    this.distance = 12,
    this.vertical = false,
    this.onMount = false,
  });
  final Object value;
  final Widget child;
  final double distance;
  final bool vertical;
  final bool onMount;

  @override
  State<DesktopReveal> createState() => _DesktopRevealState();
}

class _DesktopRevealState extends State<DesktopReveal>
    with SingleTickerProviderStateMixin {
  late final _motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 235),
    value: 1,
  );
  bool _first = true;
  bool _reduce = false;
  double _direction = 1;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduce = MediaQuery.disableAnimationsOf(context);
    if (_reduce) {
      _motion.value = 1;
    } else if (_first && widget.onMount) {
      _motion.forward(from: 0);
    }
    _first = false;
  }

  @override
  void didUpdateWidget(DesktopReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value == oldWidget.value || _reduce) return;
    final old = oldWidget.value, current = widget.value;
    _direction = old is int && current is int && current < old ? -1 : 1;
    _motion.forward(from: 0);
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ClipRect(
    child: AnimatedBuilder(
      animation: _motion,
      child: RepaintBoundary(child: widget.child),
      builder: (context, child) {
        final t = Curves.easeOutCubic.transform(_motion.value);
        final delta = _direction * (1 - t) * widget.distance;
        return Transform.translate(
          offset: widget.vertical ? Offset(0, delta) : Offset(delta, 0),
          child: Opacity(opacity: .45 + .55 * t, child: child),
        );
      },
    ),
  );
}
