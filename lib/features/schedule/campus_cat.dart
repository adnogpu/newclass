import 'package:material_ui/material_ui.dart';

import '../../core/schedule/today_agenda.dart';

enum CatScene {
  bag('背书包去上课'),
  reading('认真看书'),
  desk('趴桌等下课'),
  asleep('打个盹'),
  meal('抱饭盒'),
  battery('电量告急'),
  night('戴睡帽'),
  vacation('墨镜度假');

  const CatScene(this.label);
  final String label;

  static CatScene forDay(
    DateTime now,
    TodayAgenda? agenda, {
    required bool vacation,
  }) {
    final lesson = agenda?.focus;
    if (lesson?.status == LessonStatus.active) {
      return lesson!.minutesLeft! <= 10 ? desk : reading;
    }
    if (lesson != null &&
        (lesson.minutesLeft! <= 60 || (now.hour >= 6 && now.hour < 12))) {
      return bag;
    }
    if (now.hour >= 21 || now.hour < 6) return night;
    if (vacation && lesson == null) return CatScene.vacation;
    return lesson == null ? asleep : bag;
  }
}

class CampusCat extends StatelessWidget {
  const CampusCat(this.scene, {super.key, this.size = 62, this.active = true});
  final CatScene scene;
  final double size;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final motion =
        active &&
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled;
    final child = CustomPaint(
      key: ValueKey(scene),
      size: Size.square(size),
      painter: _CatArt(scene),
    );
    return Semantics(
      label: scene.label,
      image: true,
      child: RepaintBoundary(
        child: motion
            ? AnimatedSwitcher(
                duration: const Duration(milliseconds: 280),
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: ScaleTransition(
                    scale: Tween(begin: .84, end: 1.0).animate(animation),
                    child: child,
                  ),
                ),
                child: child,
              )
            : child,
      ),
    );
  }
}

class _CatArt extends CustomPainter {
  const _CatArt(this.scene);
  final CatScene scene;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 100);
    const ink = Color(0xff573422),
        cream = Color(0xfffff5dc),
        ginger = Color(0xffffb14d);
    const rust = Color(0xffdd682a),
        green = Color(0xff74c3a8),
        blue = Color(0xff829ddd);
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    void draw(Path p, Color? fill, [double stroke = 3]) {
      if (fill != null) {
        canvas.drawPath(
          p,
          paint
            ..color = fill
            ..style = PaintingStyle.fill,
        );
      }
      if (stroke > 0) {
        canvas.drawPath(
          p,
          paint
            ..color = ink
            ..strokeWidth = stroke
            ..style = PaintingStyle.stroke,
        );
      }
    }

    void oval(
      double x,
      double y,
      double w,
      double h,
      Color c, [
      double stroke = 0,
    ]) => draw(
      Path()
        ..addOval(Rect.fromCenter(center: Offset(x, y), width: w, height: h)),
      c,
      stroke,
    );
    void box(double x, double y, double w, double h, Color c, [double r = 6]) =>
        draw(
          Path()..addRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTWH(x, y, w, h),
              Radius.circular(r),
            ),
          ),
          c,
        );
    final sleepy =
        scene == CatScene.desk ||
        scene == CatScene.asleep ||
        scene == CatScene.night;
    oval(50, 91, 84, 10, const Color(0x24523222));
    if (scene == CatScene.bag) {
      box(5, 42, 39, 45, green, 12);
      box(4, 61, 22, 22, cream);
    }
    oval(51, 70, 55, 43, ginger, 3);
    oval(51, 76, 37, 30, cream);
    canvas.save();
    if (sleepy) canvas.translate(0, 12);
    if (scene == CatScene.bag) canvas.translate(6, 0);
    draw(
      Path()
        ..moveTo(17, 37)
        ..quadraticBezierTo(15, 2, 24, 11)
        ..lineTo(39, 22)
        ..quadraticBezierTo(49, 19, 61, 22)
        ..lineTo(77, 10)
        ..quadraticBezierTo(85, 7, 83, 37)
        ..cubicTo(102, 77, -2, 77, 17, 37)
        ..close(),
      ginger,
    );
    draw(
      Path()
        ..moveTo(22, 31)
        ..lineTo(23, 18)
        ..lineTo(33, 26)
        ..close()
        ..moveTo(67, 26)
        ..lineTo(77, 18)
        ..lineTo(78, 31)
        ..close(),
      const Color(0xffed8261),
      0,
    );
    for (final x in [41.0, 50.0, 59.0]) {
      oval(x, 27, 4, x == 50 ? 12 : 8, rust);
    }
    oval(50, 54, 36, 20, cream);
    for (final x in [35.0, 65.0]) {
      if (sleepy) {
        draw(
          Path()
            ..moveTo(x - 5, 42)
            ..relativeQuadraticBezierTo(5, 6, 10, 0),
          null,
        );
      } else {
        oval(x, 42, 6.5, 9, ink);
        oval(x - 1, 40, 2.3, 2.3, cream);
      }
      oval(x < 50 ? 26 : 74, 50, 10, 5, const Color(0xfffa8770));
    }
    draw(
      Path()
        ..moveTo(43, 52)
        ..quadraticBezierTo(47, 56, 50, 50)
        ..quadraticBezierTo(53, 56, 57, 52),
      null,
      2,
    );
    oval(50, 48, 5, 3.5, ink);
    draw(
      Path()
        ..moveTo(19, 48)
        ..lineTo(10, 46)
        ..moveTo(19, 53)
        ..lineTo(11, 55)
        ..moveTo(81, 48)
        ..lineTo(90, 46)
        ..moveTo(81, 53)
        ..lineTo(89, 55),
      null,
      2,
    );
    if (scene == CatScene.vacation) {
      box(21, 34, 25, 15, ink);
      box(54, 34, 25, 15, ink);
      draw(
        Path()
          ..moveTo(46, 39)
          ..lineTo(54, 39),
        null,
      );
      for (final x in [26.0, 59.0]) {
        oval(x + 2, 39, 6, 3, cream);
      }
    }
    if (scene == CatScene.night) {
      draw(
        Path()
          ..moveTo(31, 17)
          ..quadraticBezierTo(60, -17, 90, 19)
          ..quadraticBezierTo(69, 12, 68, 26)
          ..close(),
        blue,
      );
      box(29, 15, 43, 11, cream);
      oval(89, 19, 12, 12, cream, 2);
    }
    canvas.restore();
    switch (scene) {
      case CatScene.reading:
        draw(
          Path()
            ..moveTo(19, 59)
            ..lineTo(50, 65)
            ..lineTo(81, 59)
            ..lineTo(81, 85)
            ..lineTo(50, 91)
            ..lineTo(19, 85)
            ..close(),
          green,
        );
        draw(
          Path()
            ..moveTo(50, 65)
            ..lineTo(50, 89),
          null,
        );
      case CatScene.meal:
        box(24, 65, 52, 23, rust);
        box(21, 61, 58, 9, cream);
        oval(50, 78, 12, 8, cream);
      case CatScene.battery:
        box(24, 64, 50, 23, cream);
        box(74, 70, 6, 11, ink, 2);
        box(29, 69, 9, 13, rust, 2);
      case CatScene.desk:
        box(6, 79, 88, 11, ginger);
      case CatScene.asleep || CatScene.night:
        box(15, 77, 70, 14, scene == CatScene.night ? blue : green);
      case CatScene.bag:
        draw(
          Path()
            ..moveTo(27, 56)
            ..lineTo(38, 82),
          null,
          5,
        );
      case CatScene.vacation:
        box(29, 63, 42, 18, green);
        box(43, 63, 14, 18, cream);
    }
    final holding = [
      CatScene.meal,
      CatScene.battery,
      CatScene.reading,
    ].contains(scene);
    final shift = holding ? 26.0 : 15.0;
    for (final x in [50 - shift, 50 + shift]) {
      oval(
        x,
        holding
            ? 77
            : sleepy
            ? 81
            : 86,
        16,
        12,
        cream,
        2.5,
      );
    }
  }

  @override
  bool shouldRepaint(_CatArt oldDelegate) => oldDelegate.scene != scene;
}
