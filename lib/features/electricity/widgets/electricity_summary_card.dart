import 'package:material_ui/material_ui.dart';

import '../../../core/models/electricity_balance.dart';
import '../../../core/models/room_ref.dart';

class ElectricitySummaryCard extends StatelessWidget {
  const ElectricitySummaryCard({
    super.key,
    required this.balance,
    required this.room,
    required this.roomLabel,
    required this.updatedLabel,
  });

  final ElectricityBalance? balance;
  final RoomRef? room;
  final String roomLabel;
  final String updatedLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final degree = balance?.displayDegree ?? '';
    final roomName = room?.displayName ?? '';
    return Column(
      children: [
        Row(
          children: [
            Icon(Icons.apartment_rounded, size: 20, color: scheme.primary),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                roomName.isEmpty ? roomLabel : roomName,
                style: theme.textTheme.titleMedium,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Divider(height: 1, thickness: 1, color: scheme.outlineVariant),
        const SizedBox(height: 44),
        Text(
          '剩余电量',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: scheme.onSurfaceVariant,
            letterSpacing: 1.5,
          ),
        ),
        const SizedBox(height: 8),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                degree.isEmpty ? '—' : degree,
                style: TextStyle(
                  color: scheme.primary,
                  fontSize: 76,
                  height: 1.15,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -2,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 8),
              Text('度', style: theme.textTheme.titleLarge),
            ],
          ),
        ),
        if (updatedLabel.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            updatedLabel,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
        const SizedBox(height: 32),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: AspectRatio(
            aspectRatio: 340 / 146,
            child: CustomPaint(
              painter: _CampusPainter(
                ink: scheme.primary,
                paper: scheme.surface,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _CampusPainter extends CustomPainter {
  const _CampusPainter({required this.ink, required this.paper});

  final Color ink;
  final Color paper;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 340, size.height / 146);
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 1.2
      ..color = ink.withValues(alpha: .42);
    final fill = Paint()..color = paper;
    void line(double x, double y, double endX, double endY) =>
        canvas.drawLine(Offset(x, y), Offset(endX, endY), pen);

    // Sky and distant rooflines.
    canvas.drawCircle(
      const Offset(233, 52),
      19,
      Paint()..color = ink.withValues(alpha: .07),
    );
    canvas.drawPath(
      Path()
        ..moveTo(90, 42)
        ..lineTo(96, 42)
        ..cubicTo(97, 35, 103, 33, 109, 35)
        ..cubicTo(112, 21, 133, 23, 134, 37)
        ..quadraticBezierTo(143, 33, 147, 42)
        ..lineTo(158, 42)
        ..moveTo(115, 47)
        ..lineTo(138, 47),
      pen,
    );
    for (final bird in [const Offset(181, 28), const Offset(197, 19)]) {
      canvas.drawPath(
        Path()
          ..moveTo(bird.dx, bird.dy)
          ..relativeQuadraticBezierTo(4, 0, 6, 4)
          ..relativeQuadraticBezierTo(1, -4, 6, -5),
        pen,
      );
    }
    void dorm(double x, double roof, int bays) {
      final width = bays * 14.0 + 8;
      final wall = Rect.fromLTRB(x, roof, x + width, 138);
      canvas.drawRect(wall, fill);
      canvas.drawRect(wall, pen);
      line(x - 3, roof - 3, x + width + 3, roof - 3);
      line(x + 6, roof - 3, x + 6, roof - 9);
      line(x + 6, roof - 9, x + 21, roof - 9);
      line(x + 21, roof - 9, x + 21, roof - 3);
      for (var y = roof + 7; y < 134; y += 12) {
        for (var i = 0; i < bays; i++) {
          final window = Rect.fromLTWH(x + 7 + 14 * i, y, 6, 5);
          canvas.drawRect(window, pen);
          if (i.isEven) line(window.center.dx, y, window.center.dx, y + 5);
        }
      }
    }

    dorm(115, 105, 4);
    dorm(191, 79, 6);
    dorm(266, 93, 3);

    // Small trees in front of the dorms.
    pen.color = ink.withValues(alpha: .62);
    for (final x in <double>[20, 86, 102, 176, 190, 257, 315]) {
      final top = 94 + x % 23;
      final crown = Rect.fromLTRB(x - 8, top, x + 8, 131);
      canvas.drawOval(crown, fill);
      canvas.drawOval(crown, pen);
      line(x, top + 10, x, 138);
      line(x, top + 17, x + 4, top + 13);
    }

    // The two spans meet at the insulators on the crossarms.
    pen.color = ink.withValues(alpha: .82);
    for (final dx in <double>[-12, 12]) {
      canvas.drawPath(
        Path()
          ..moveTo(1, dx < 0 ? 28 : 40)
          ..quadraticBezierTo(23, 31, 53 + dx, 15)
          ..quadraticBezierTo(142, 87, 289 + dx * .6, 56)
          ..quadraticBezierTo(321, 51, 339, dx < 0 ? 35 : 44),
        pen,
      );
    }
    void pole(double x, double scale) {
      canvas.save();
      canvas.translate(x, 138);
      canvas.scale(scale);
      const shaft = Rect.fromLTWH(-2, -130, 4, 130);
      canvas.drawRect(shaft, fill);
      canvas.drawRect(shaft, pen);
      line(-17, -118, 17, -118);
      line(-14, -105, 14, -105);
      for (final side in <double>[-1, 1]) {
        line(12 * side, -123, 12 * side, -118);
        line(10 * side, -123, 14 * side, -123);
        line(14 * side, -118, 2 * side, -105);
        line(12 * side, -105, 2 * side, -94);
      }
      canvas.restore();
    }

    pole(289, 2 / 3);
    pole(53, 1);
    line(4, 138, 336, 138);
    line(29, 143, 65, 143);
    line(73, 143, 81, 143);
    line(268, 143, 304, 143);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_CampusPainter oldDelegate) =>
      ink != oldDelegate.ink || paper != oldDelegate.paper;
}
