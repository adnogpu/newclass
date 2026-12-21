import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/physics.dart';
import 'package:material_ui/material_ui.dart';

/// 预加载 AndroidLiquidGlass + Haze 风格 GLSL 片元着色器
abstract final class LiquidGlassShaders {
  static ui.FragmentProgram? _program;
  static bool _attempted = false;

  static ui.FragmentProgram? get program => _program;

  static Future<void> init() async {
    if (_attempted) return;
    _attempted = true;
    try {
      _program = await ui.FragmentProgram.fromAsset('shaders/liquid_glass.frag');
    } catch (_) {
      _program = null;
    }
  }
}

ui.ImageFilter _fallbackGlassFilter(double sigma) {
  const matrix = <double>[
    1.44, -0.39, -0.05, 0, 0,
    -0.12, 1.17, -0.05, 0, 0,
    -0.12, -0.39, 1.51, 0, 0,
    0, 0, 0, 1, 0,
  ];
  return ui.ImageFilter.compose(
    outer: const ColorFilter.matrix(matrix),
    inner: ui.ImageFilter.blur(
      sigmaX: sigma,
      sigmaY: sigma,
      tileMode: TileMode.mirror,
    ),
  );
}

ui.ImageFilter _buildGlassFilter({
  required double sigma,
  required double radiusPx,
  required bool dark,
  required double refraction,
  required double lightShift,
  required double tintAlpha,
}) {
  final prog = LiquidGlassShaders.program;
  if (prog != null && ui.ImageFilter.isShaderFilterSupported) {
    final shader = prog.fragmentShader()
      ..setFloat(0, 1.0)
      ..setFloat(1, 1.0)
      ..setFloat(2, radiusPx)
      ..setFloat(3, dark ? 1.0 : 0.0)
      ..setFloat(4, refraction)
      ..setFloat(5, lightShift)
      ..setFloat(6, tintAlpha);
    final shaderFilter = ui.ImageFilter.shader(
      shader,
      filterQuality: FilterQuality.medium,
    );
    if (sigma <= 0.1) return shaderFilter;
    return ui.ImageFilter.compose(
      outer: shaderFilter,
      inner: ui.ImageFilter.blur(
        sigmaX: sigma,
        sigmaY: sigma,
        tileMode: TileMode.mirror,
      ),
    );
  }
  return _fallbackGlassFilter(sigma);
}

/// 实时液态玻璃容器（AndroidLiquidGlass 球面折射/角部色散 + Haze 晶体微噪点 + 菲涅耳双层镜面描边）
class LiquidGlass extends StatelessWidget {
  const LiquidGlass({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(24)),
    this.padding,
    this.margin,
    this.blur = 20,
    this.opacity = 1.0,
    this.refraction = 1.0,
    this.lightShift = 0.0,
    this.shadow = true,
    this.ownBackdrop = false,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final double blur;
  final double opacity;
  final double refraction;
  final double lightShift;
  final bool shadow;
  final bool ownBackdrop;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final resolvedRadius = borderRadius.resolve(
      Directionality.maybeOf(context) ?? TextDirection.ltr,
    );
    final useShader =
        LiquidGlassShaders.program != null && ui.ImageFilter.isShaderFilterSupported;

    final boxShadow = shadow
        ? [
            BoxShadow(
              color: colors.shadow.withValues(alpha: dark ? 0.36 : 0.12),
              blurRadius: 24,
              offset: const Offset(0, 10),
            ),
            BoxShadow(
              color: colors.primary.withValues(alpha: dark ? 0.14 : 0.12),
              blurRadius: 26,
              spreadRadius: -8,
              offset: const Offset(0, 6),
            ),
          ]
        : null;

    final surfaceDeco = (blur > 0 && useShader)
        ? BoxDecoration(
            borderRadius: borderRadius,
            color: (dark ? colors.surfaceContainerLowest : Colors.white)
                .withValues(alpha: (dark ? 0.10 : 0.10) * opacity),
          )
        : BoxDecoration(
            borderRadius: borderRadius,
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: dark
                  ? [
                      colors.surfaceContainerHigh.withValues(alpha: 0.46 * opacity),
                      colors.surfaceContainerLowest.withValues(alpha: 0.54 * opacity),
                    ]
                  : [
                      Colors.white.withValues(alpha: 0.62 * opacity),
                      colors.surfaceContainerLow.withValues(alpha: 0.46 * opacity),
                    ],
            ),
          );

    Widget content = Stack(
      children: [
        Container(
          padding: padding,
          decoration: surfaceDeco,
          child: child,
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: _LiquidRimPainter(
                borderRadius: resolvedRadius,
                dark: dark,
                accent: colors.primary,
                shaderActive: blur > 0 && useShader,
              ),
            ),
          ),
        ),
      ],
    );

    if (blur > 0) {
      final filter = _buildGlassFilter(
        sigma: blur,
        radiusPx: resolvedRadius.topLeft.x * dpr,
        dark: dark,
        refraction: refraction,
        lightShift: lightShift,
        tintAlpha: opacity,
      );
      final hasGroup = !ownBackdrop && BackdropGroup.of(context) != null;
      content = ClipRRect(
        borderRadius: borderRadius,
        child: hasGroup
            ? BackdropFilter.grouped(filter: filter, child: content)
            : BackdropFilter(filter: filter, child: content),
      );
    } else {
      content = ClipRRect(borderRadius: borderRadius, child: content);
    }

    return Container(
      margin: margin,
      decoration: BoxDecoration(borderRadius: borderRadius, boxShadow: boxShadow),
      child: content,
    );
  }
}

class _LiquidRimPainter extends CustomPainter {
  const _LiquidRimPainter({
    required this.borderRadius,
    required this.dark,
    required this.accent,
    required this.shaderActive,
  });

  final BorderRadius borderRadius;
  final bool dark;
  final Color accent;
  final bool shaderActive;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rr = borderRadius.toRRect(rect);

    canvas.save();
    canvas.clipRRect(rr);

    final sheen = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      stops: const [0.0, 0.34, 1.0],
      colors: [
        Colors.white.withValues(alpha: dark ? 0.13 : (shaderActive ? 0.28 : 0.42)),
        Colors.white.withValues(alpha: 0.0),
        Colors.white.withValues(alpha: 0.0),
      ],
    ).createShader(rect);
    canvas.drawRect(rect, Paint()..shader = sheen);

    final glare = RadialGradient(
      center: const Alignment(-0.82, -1.0),
      radius: 0.9,
      colors: [
        Colors.white.withValues(alpha: dark ? 0.14 : 0.32),
        Colors.white.withValues(alpha: 0.0),
      ],
    ).createShader(rect);
    canvas.drawRect(rect, Paint()..shader = glare);

    final caustic = RadialGradient(
      center: const Alignment(0.95, 1.05),
      radius: 0.85,
      colors: [
        accent.withValues(alpha: dark ? 0.18 : 0.16),
        Colors.transparent,
      ],
    ).createShader(rect);
    canvas.drawRect(rect, Paint()..shader = caustic);

    canvas.restore();

    final rim = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        stops: const [0.0, 0.46, 1.0],
        colors: dark
            ? [
                Colors.white.withValues(alpha: 0.56),
                Colors.white.withValues(alpha: 0.10),
                accent.withValues(alpha: 0.38),
              ]
            : [
                Colors.white.withValues(alpha: 0.96),
                Colors.white.withValues(alpha: 0.34),
                Colors.white.withValues(alpha: 0.84),
              ],
      ).createShader(rect);
    canvas.drawRRect(rr.deflate(0.6), rim);

    final inner = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: dark
            ? [
                Colors.white.withValues(alpha: 0.20),
                Colors.transparent,
                accent.withValues(alpha: 0.20),
              ]
            : [
                Colors.white.withValues(alpha: 0.62),
                Colors.transparent,
                accent.withValues(alpha: 0.24),
              ],
      ).createShader(rect);
    canvas.drawRRect(rr.deflate(1.9), inner);
  }

  @override
  bool shouldRepaint(covariant _LiquidRimPainter old) =>
      old.dark != dark ||
      old.borderRadius != borderRadius ||
      old.accent != accent ||
      old.shaderActive != shaderActive;
}

/// MIUIX 风格欠阻尼弹簧按压回弹容器
class SpringPressable extends StatefulWidget {
  const SpringPressable({
    super.key,
    required this.child,
    this.onTap,
    this.scale = 0.962,
  });

  final Widget child;
  final VoidCallback? onTap;
  final double scale;

  @override
  State<SpringPressable> createState() => _SpringPressableState();
}

class _SpringPressableState extends State<SpringPressable>
    with SingleTickerProviderStateMixin {
  static const _spring = SpringDescription(mass: 1.0, stiffness: 520.0, damping: 26.0);
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController.unbounded(vsync: this, value: 1.0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _to(double target) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.value = target;
      return;
    }
    _c.animateWith(
      SpringSimulation(_spring, _c.value, target, _c.velocity.clamp(-8.0, 8.0)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTapDown: (_) => _to(widget.scale),
      onTapCancel: () => _to(1.0),
      onTapUp: (_) => _to(1.0),
      onTap: widget.onTap,
      child: AnimatedBuilder(
        animation: _c,
        child: widget.child,
        builder: (context, child) => Transform.scale(
          scale: _c.value.clamp(0.90, 1.04),
          child: child,
        ),
      ),
    );
  }
}

/// Lottie 风格 120Hz 矢量微动效图标：选中瞬间触发弹簧微弹与 6 向轻柔粒子光环
class LiquidSparkIcon extends StatefulWidget {
  const LiquidSparkIcon({
    super.key,
    required this.icon,
    required this.selected,
    required this.color,
    this.size = 23,
    this.reduceMotion = false,
  });

  final IconData icon;
  final bool selected;
  final Color color;
  final double size;
  final bool reduceMotion;

  @override
  State<LiquidSparkIcon> createState() => _LiquidSparkIconState();
}

class _LiquidSparkIconState extends State<LiquidSparkIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 380),
      value: 1.0,
    );
  }

  @override
  void didUpdateWidget(covariant LiquidSparkIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selected && !oldWidget.selected && !widget.reduceMotion) {
      _c.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        final t = _c.value;
        double scale = widget.selected ? 1.07 : 1.0;
        if (widget.selected && t < 1.0 && !widget.reduceMotion) {
          scale = 1.07 + math.sin(t * math.pi * 2.0) * (1.0 - t) * 0.24;
        }
        return CustomPaint(
          painter: (widget.selected && t < 1.0 && !widget.reduceMotion)
              ? _NavSparkPainter(progress: t, color: widget.color)
              : null,
          child: Transform.scale(
            scale: scale,
            child: Icon(widget.icon, size: widget.size, color: widget.color),
          ),
        );
      },
    );
  }
}

class _NavSparkPainter extends CustomPainter {
  const _NavSparkPainter({required this.progress, required this.color});

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final t = Curves.easeOutCubic.transform(progress);
    final fade = (1.0 - progress).clamp(0.0, 1.0);
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5 * fade
      ..color = color.withValues(alpha: 0.40 * fade);
    canvas.drawCircle(center, 9.0 + t * 12.0, ring);

    final dot = Paint()..color = color.withValues(alpha: 0.72 * fade);
    const rays = 6;
    for (var i = 0; i < rays; i++) {
      final a = (i * 2 * math.pi / rays) - math.pi / 6;
      final dist = 10.0 + t * 13.0;
      canvas.drawCircle(
        center + Offset(math.cos(a) * dist, math.sin(a) * dist),
        (2.1 * fade).clamp(0.35, 2.1),
        dot,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _NavSparkPainter old) => old.progress != progress;
}
