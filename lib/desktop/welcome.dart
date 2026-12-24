import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

class DesktopWelcome extends StatelessWidget {
  const DesktopWelcome({
    super.key,
    required this.account,
    required this.password,
    required this.room,
    required this.roomError,
    required this.obscurePassword,
    required this.onTogglePassword,
    required this.saving,
    required this.onSubmit,
  });

  final TextEditingController account;
  final TextEditingController password;
  final TextEditingController room;
  final String? roomError;
  final bool obscurePassword;
  final VoidCallback onTogglePassword;
  final bool saving;
  final VoidCallback? onSubmit;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final reduced = MediaQuery.disableAnimationsOf(context);
    return Scaffold(
      backgroundColor: dark ? const Color(0xff141922) : Colors.white,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, bounds) {
            final split = bounds.maxWidth >= 720;
            final compact = bounds.maxHeight < 650;
            final sceneWidth = math.min(
              bounds.maxWidth * .49,
              bounds.maxWidth - 424,
            );
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (split)
                  SizedBox(
                    width: sceneWidth,
                    child: RepaintBoundary(
                      child: ClipRect(
                        child: CustomPaint(
                          painter: _CampusPainter(dark),
                          child: Align(
                            alignment: Alignment.topLeft,
                            child: Padding(
                              padding: EdgeInsets.all(
                                math.min(44, sceneWidth * .08),
                              ),
                              child: const _Wordmark(onSky: true),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                Expanded(
                  child: Center(
                    child: SingleChildScrollView(
                      padding: EdgeInsets.symmetric(
                        horizontal: bounds.maxWidth < 400 ? 18 : 24,
                        vertical: compact ? 20 : 36,
                      ),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 380),
                        child: TweenAnimationBuilder<double>(
                          tween: Tween(begin: reduced ? 1.0 : 0.0, end: 1.0),
                          duration: reduced
                              ? Duration.zero
                              : const Duration(milliseconds: 360),
                          curve: Curves.easeOutCubic,
                          builder: (_, value, child) => Opacity(
                            opacity: reduced ? 1 : value,
                            child: Transform.translate(
                              offset: Offset(0, reduced ? 0 : 10 * (1 - value)),
                              child: child,
                            ),
                          ),
                          child: _form(context, dark, split, compact),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _form(BuildContext context, bool dark, bool split, bool compact) {
    final scheme = Theme.of(context).colorScheme;
    final ink = dark ? const Color(0xfff0f4fc) : const Color(0xff16233a);
    final secondary = dark ? const Color(0xffaab7cd) : const Color(0xff5e6c82);
    final accent = dark ? const Color(0xff83b5ff) : const Color(0xff1a62da);
    final edge = dark ? const Color(0xff424f64) : const Color(0xffccd5e2);
    final gap = SizedBox(height: compact ? 14 : 20);
    final section = SizedBox(height: compact ? 22 : 32);
    OutlineInputBorder border(Color color, [double width = 1]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: BorderSide(color: color, width: width),
        );

    Widget field(
      String label,
      TextEditingController controller,
      String hint, {
      String? autofill,
      bool secret = false,
      bool numeric = false,
    }) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExcludeSemantics(
          child: Text(
            label,
            style: TextStyle(
              color: ink,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(height: 8),
        Semantics(
          label: label,
          child: TextField(
            controller: controller,
            obscureText: secret && obscurePassword,
            autocorrect: false,
            enableSuggestions: !secret,
            autofillHints: autofill == null ? null : [autofill],
            keyboardType: numeric ? TextInputType.number : TextInputType.text,
            textInputAction: numeric
                ? TextInputAction.done
                : TextInputAction.next,
            onSubmitted: numeric ? (_) => onSubmit?.call() : null,
            inputFormatters: numeric
                ? [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(6),
                  ]
                : null,
            style: TextStyle(fontSize: 15, color: ink, height: 1.4),
            cursorColor: accent,
            decoration: InputDecoration(
              isDense: true,
              filled: true,
              fillColor: dark
                  ? const Color(0xff1c2431)
                  : const Color(0xfffcfdff),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 13,
              ),
              hintText: hint,
              hintStyle: TextStyle(
                color: secondary,
                fontWeight: FontWeight.normal,
                fontSize: 14,
              ),
              enabledBorder: border(edge),
              focusedBorder: border(accent, 1.6),
              errorBorder: border(scheme.error),
              focusedErrorBorder: border(scheme.error, 1.6),
              helperText: numeric ? '打开宿舍电费时才会查询' : null,
              helperStyle: TextStyle(fontSize: 12, color: secondary),
              errorText: numeric ? roomError : null,
              suffixIcon: secret
                  ? IconButton(
                      tooltip: obscurePassword ? '显示密码' : '隐藏密码',
                      color: secondary,
                      iconSize: 19,
                      onPressed: onTogglePassword,
                      icon: Icon(
                        obscurePassword
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                      ),
                    )
                  : null,
            ),
          ),
        ),
      ],
    );

    return AutofillGroup(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!split) ...[const _Wordmark(onSky: false), section],
          Text(
            '欢迎使用 NewClass',
            style: TextStyle(
              color: ink,
              fontSize: 28,
              fontWeight: FontWeight.w700,
              height: 1.3,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '南京理工大学泰州科技学院',
            style: TextStyle(color: secondary, fontSize: 15),
          ),
          section,
          field('教务账号', account, '请输入教务账号', autofill: AutofillHints.username),
          gap,
          field(
            '密码',
            password,
            '请输入教务密码',
            autofill: AutofillHints.password,
            secret: true,
          ),
          gap,
          field('宿舍房间号', room, '3–6 位数字', numeric: true),
          section,
          FilledButton(
            onPressed: onSubmit,
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 48),
              backgroundColor: const Color(0xff1960d9),
              foregroundColor: Colors.white,
              disabledBackgroundColor: dark
                  ? const Color(0xff274574)
                  : const Color(0xffd8e7ff),
              disabledForegroundColor: dark
                  ? const Color(0xffc2d8fa)
                  : const Color(0xff365e97),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(9),
              ),
              textStyle: const TextStyle(
                fontFamily: 'Microsoft YaHei UI',
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
            child: Text(saving ? '正在保存…' : '开始使用'),
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.lock_outline_rounded, color: secondary, size: 15),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  '账号和密码保存在本机的安全存储中',
                  style: TextStyle(color: secondary, fontSize: 12.5),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Wordmark extends StatelessWidget {
  const _Wordmark({required this.onSky});
  final bool onSky;

  @override
  Widget build(BuildContext context) {
    final color = onSky
        ? Colors.white
        : Theme.of(context).colorScheme.onSurface;
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Row(
        children: [
          Image.asset(
            'assets/desktop_icon.png',
            width: 44,
            height: 44,
            excludeFromSemantics: true,
            filterQuality: FilterQuality.high,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
          const SizedBox(width: 10),
          Text(
            'NewClass',
            style: TextStyle(
              fontSize: 25,
              fontWeight: FontWeight.w700,
              letterSpacing: -.7,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

// The scene is anchored at the foot of the tower. Only the sky, wings and
// foreground extend with the window, keeping the clock face circular.
class _CampusPainter extends CustomPainter {
  const _CampusPainter(this.dark);
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final unit = math.min(size.width / 470, size.height / 650);
    final half = size.width / (2 * unit);
    final horizon = size.height * .79 / unit;
    final bottom = size.height / unit - horizon;
    canvas.save();
    canvas.translate(size.width / 2, horizon * unit);
    canvas.scale(unit);
    final sky = Rect.fromLTRB(-half, -horizon, half, bottom);
    final brush = Paint();
    Color tone(int day, int night) => Color(dark ? night : day);
    void box(double x, double y, double w, double h, Color color) =>
        canvas.drawRect(Rect.fromLTWH(x, y, w, h), brush..color = color);
    void oval(double x, double y, double rx, double ry, Color color) =>
        canvas.drawOval(
          Rect.fromCenter(center: Offset(x, y), width: rx * 2, height: ry * 2),
          brush..color = color,
        );
    void shape(List<Offset> points, Color color) =>
        canvas.drawPath(Path()..addPolygon(points, true), brush..color = color);
    void line(Offset a, Offset b, double width, Color color) => canvas.drawLine(
      a,
      b,
      brush
        ..strokeWidth = width
        ..color = color,
    );

    canvas.drawRect(
      sky,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: dark
              ? const [
                  Color(0xff101f43),
                  Color(0xff254a7b),
                  Color(0xff846f91),
                  Color(0xfff0b184),
                ]
              : const [
                  Color(0xff225bb5),
                  Color(0xff549fe8),
                  Color(0xffabe0fa),
                  Color(0xffffefcc),
                ],
          stops: const [0, .32, .6, .8],
        ).createShader(sky),
    );
    final sun = Offset(half * .59, -horizon * .49);
    final glow = Rect.fromCircle(center: sun, radius: 215);
    canvas.drawCircle(
      sun,
      215,
      Paint()
        ..shader = RadialGradient(
          colors: [
            tone(0xfffff9d7, 0xffffd8ab),
            tone(0x77fff8df, 0x40ffb084),
            const Color(0x00fff6da),
          ],
          stops: const [0, .32, 1],
        ).createShader(glow),
    );
    canvas.drawCircle(sun, 28, brush..color = tone(0xfffffff3, 0xffffe4be));

    void cloud(double x, double y, double scale) {
      canvas.save();
      canvas.translate(x, y);
      canvas.scale(scale);
      final rim = Path()
        ..moveTo(-168, 0)
        ..quadraticBezierTo(-154, -14, -123, -12)
        ..cubicTo(-117, -36, -92, -48, -70, -40)
        ..cubicTo(-56, -106, 27, -101, 44, -49)
        ..quadraticBezierTo(80, -56, 95, -24)
        ..quadraticBezierTo(117, -27, 130, -10)
        ..quadraticBezierTo(158, -8, 176, 0)
        ..cubicTo(130, 6, 98, 5, 66, 4)
        ..cubicTo(22, 14, -61, 12, -98, 4)
        ..quadraticBezierTo(-128, 7, -168, 0)
        ..close();
      canvas.drawPath(
        rim,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topRight,
            end: Alignment.bottomLeft,
            colors: [
              tone(0xfffffff9, 0xffce9c9e),
              tone(0xffe6f6ff, 0xff655f8a),
              tone(0x99acd4fa, 0x99293e69),
            ],
          ).createShader(rim.getBounds()),
      );
      final shade = Path()
        ..moveTo(-168, 0)
        ..quadraticBezierTo(-124, -8, -105, -6)
        ..quadraticBezierTo(-87, -36, -56, -26)
        ..cubicTo(-39, -70, 5, -66, 28, -26)
        ..quadraticBezierTo(56, -34, 78, -9)
        ..quadraticBezierTo(128, -7, 155, 0)
        ..cubicTo(94, 3, 42, -3, 12, 4)
        ..quadraticBezierTo(-53, 8, -168, 0)
        ..close();
      canvas.drawPath(
        shade,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              tone(0x99b5d8f9, 0x96324d7d),
              tone(0x44ffffff, 0x33445979),
            ],
          ).createShader(shade.getBounds()),
      );
      canvas.restore();
    }

    cloud(-half * .87, -horizon * .51, 1.3);
    cloud(half * .94, -horizon * .67, .78);
    cloud(half * .83, -horizon * .28, 1.15);
    cloud(-half * .43, -horizon * .32, .54);

    final distant = tone(0xff90bbcc, 0xff3f5174);
    for (double x = -half; x < half; x += 36) {
      final height = 88 + 18 * math.sin(x * .07) + 14 * math.cos(x);
      box(x, -height, 37, height, distant);
      oval(x, -89, 38, 33 + 6 * math.sin(x * .1), tone(0xff77aeb4, 0xff374e6b));
    }
    final lawn = Rect.fromLTRB(-half, -8, half, bottom);
    canvas.drawRect(
      lawn,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [tone(0xffbed987, 0xff487275), tone(0xff428a7a, 0xff142940)],
        ).createShader(lawn),
    );
    final stone = tone(0xffffe9c2, 0xffb09083);
    final trim = tone(0xfffff6da, 0xffdfb796);
    final shadow = tone(0xffb98f80, 0xff524862);
    final brick = tone(0xffd88b68, 0xff855466);
    final roof = tone(0xff375979, 0xff212e50);
    final glass = tone(0xff416080, 0xff283650);
    final reflection = tone(0xff7daac2, 0xffffcc83);

    // Recessed windows and a projecting cornice on both classroom wings.
    box(-half, -106, 2 * half, 106, stone);
    box(-half, -121, 2 * half, 16, roof);
    box(-half, -108, 2 * half, 5, trim);
    box(-half, -103, 2 * half, 5, shadow);
    for (int side in [-1, 1]) {
      canvas.save();
      canvas.scale(side.toDouble(), 1);
      for (double x = 66; x < half; x += 32) {
        box(x, -98, 25, 95, brick);
        for (int floor = 0; floor < 3; floor++) {
          final y = -92.0 + floor * 31;
          box(x + 4, y, 17, 21, glass);
          if (!dark || (floor + x.toInt() ~/ 32) % 3 == 1) {
            box(x + 6, y + 5, 13, 15, reflection);
          }
          box(x + 12, y, 1.5, 21, trim);
          box(x + 2, y + 21, 21, 2, stone);
        }
      }
      canvas.restore();
    }
    box(-half, -7, 2 * half, 7, shadow);
    void arch(double x, double base, double w, double h, Color color) {
      final top = base - h + w / 2;
      canvas.drawPath(
        Path()
          ..moveTo(x - w / 2, base)
          ..lineTo(x - w / 2, top)
          ..arcTo(
            Rect.fromCircle(center: Offset(x, top), radius: w / 2),
            math.pi,
            math.pi,
            false,
          )
          ..lineTo(x + w / 2, base)
          ..close(),
        brush..color = color,
      );
    }

    // Lantern, copper roof and flagpole.
    box(-1.5, -370, 3, 53, roof);
    oval(0, -370, 3, 3, trim);
    shape(const [Offset(-36, -298), Offset(0, -350), Offset(36, -298)], roof);
    shape([
      const Offset(0, -350),
      const Offset(36, -298),
      const Offset(11, -298),
    ], tone(0xff6795a5, 0xff50607b));
    box(-29, -298, 58, 53, stone);
    box(-29, -298, 58, 6, shadow);
    for (double x in [-16.0, 0.0, 16.0]) {
      arch(x, -255, 11, 32, roof);
    }
    box(-35, -254, 70, 6, trim);
    shape(const [
      Offset(-62, -230),
      Offset(-33, -248),
      Offset(33, -248),
      Offset(62, -230),
    ], roof);
    // Tower facade, with sunlight falling on its right edge.
    box(-54, -230, 108, 230, brick);
    box(-54, -230, 13, 230, shadow);
    box(42, -230, 12, 230, stone);
    for (double x in [-43.0, 37.0]) {
      box(x, -230, 6, 224, trim);
    }
    box(-60, -232, 120, 8, trim);
    box(-54, -224, 108, 5, shadow);
    box(-56, -151, 112, 6, trim);
    box(-54, -145, 108, 4, shadow);
    for (double x in [-19.0, 0.0, 19.0]) {
      arch(x, -88, 14, 44, stone);
      arch(x, -90, 10, 39, glass);
      box(x - 3, -117, 6, 25, reflection);
    }
    const center = Offset(0, -185);
    canvas.drawCircle(center, 32, brush..color = shadow);
    canvas.drawCircle(center, 30, brush..color = trim);
    canvas.drawCircle(center, 27, brush..color = roof);
    canvas.drawCircle(center, 24, brush..color = const Color(0xfffff2cc));
    for (int i = 0; i < 12; i++) {
      final a = i * math.pi / 6;
      final dir = Offset(math.cos(a), math.sin(a));
      line(center + dir * 19, center + dir * 22, 1.6, roof);
    }
    line(center, center + const Offset(-11, -7), 3, roof);
    line(center, center + const Offset(14, -10), 2, roof);
    oval(0, -185, 2.4, 2.4, roof);
    box(-62, -77, 124, 77, stone);
    box(-68, -80, 136, 7, trim);
    box(-62, -73, 124, 5, shadow);
    arch(0, 0, 60, 63, shadow);
    arch(0, 0, 49, 58, glass);
    box(-21, -33, 42, 33, roof);
    box(-1, -33, 2, 33, stone);
    for (double x in [-52.0, 38.0]) {
      box(x, -68, 14, 68, trim);
      box(x - 3, -9, 20, 9, shadow);
    }
    shape([
      const Offset(-53, 0),
      const Offset(53, 0),
      Offset(bottom * .95, bottom),
      Offset(-bottom * 1.46, bottom),
    ], tone(0xffefdfbf, 0xff575871));
    for (int i = 0; i < 4; i++) {
      final w = 62.0 + i * 5;
      box(-w, i * 4.0, w * 2, 4, shadow);
      box(-w, i * 4.0, w * 2, 1.8, trim);
    }

    void tree(double x, double y, double s, bool near) {
      canvas.save();
      canvas.translate(x, y);
      canvas.scale(s);
      final trunk = tone(0xff34586a, 0xff19273e);
      final deep = near
          ? tone(0xff155666, 0xff132740)
          : tone(0xff357d79, 0xff24425b);
      final mid = near
          ? tone(0xff237b74, 0xff1d4252)
          : tone(0xff6aab7e, 0xff365e67);
      final light = near
          ? tone(0xff6ab578, 0xff3b6264)
          : tone(0xffb1d779, 0xff648077);
      oval(-24, 0, 58, 5, tone(0x44305b62, 0x66121c36));
      oval(0, -75, 36, 43, deep);
      oval(-24, -67, 24, 21, deep);
      oval(25, -71, 25, 26, deep);
      shape(const [
        Offset(-5, 0),
        Offset(-1, -84),
        Offset(2, -84),
        Offset(5, 0),
      ], trunk);
      line(const Offset(0, -28), const Offset(-25, -62), 3, trunk);
      line(const Offset(0, -39), const Offset(24, -69), 3, trunk);
      oval(-16, -89, 29, 24, mid);
      oval(7, -109, 28, 27, mid);
      oval(28, -88, 22, 25, mid);
      oval(8, -119, 22, 18, light);
      oval(26, -108, 17, 15, light);
      oval(42, -94, 10, 11, light);
      canvas.restore();
    }

    for (double x = 118; x < half + 60; x += 70) {
      tree(-x, 12, .72 + .16 * math.cos(x), false);
      tree(x, 17, .83 + .12 * math.sin(x), false);
    }
    tree(-half * .8, bottom * .39, 1.52, true);
    tree(half * .9, bottom * .46, 1.78, true);
    for (int i = 0; i < 5; i++) {
      final y = bottom * (.52 + i * .11);
      final x = half * (.35 + i * .14);
      shape([
        Offset(x, y),
        Offset(x + 64, y),
        Offset(x - 131, y + 39),
        Offset(x - 218, y + 42),
      ], tone(0x33325872, 0x44162340));
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_CampusPainter oldDelegate) => oldDelegate.dark != dark;
}
