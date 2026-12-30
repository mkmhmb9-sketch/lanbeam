import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Calm matte slate-cobalt LanBeam emblem matching Desktop, Web, and Adaptive Icons.
class LanBeamLogo extends StatelessWidget {
  const LanBeamLogo({super.key, this.size = 32});

  final double size;

  @override
  Widget build(BuildContext context) {
    final radius = size * 0.226;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF2557CC), Color(0xFF183D99)],
        ),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.14),
          width: math.max(0.6, size * 0.012),
        ),
      ),
      child: CustomPaint(
        painter: _LanBeamMarkPainter(),
      ),
    );
  }
}

class _LanBeamMarkPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 512.0;

    // Outer subtle wireless wave arc
    final outerArcPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.46)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 20 * s
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      Rect.fromCircle(center: Offset(256 * s, 242.38 * s), radius: 112 * s),
      -math.pi / 2 - 0.7956,
      1.5912,
      false,
      outerArcPaint,
    );

    // Inner wireless wave arc
    final innerArcPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.88)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 20 * s
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      Rect.fromCircle(center: Offset(256 * s, 244.17 * s), radius: 68 * s),
      -math.pi / 2 - 0.7836,
      1.5673,
      false,
      innerArcPaint,
    );

    // Opposing bidirectional transfer arrows
    final arrowPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 24 * s
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // Upper arrow pointing right
    canvas.drawLine(Offset(154 * s, 274 * s), Offset(352 * s, 274 * s), arrowPaint);
    final rightHead = Path()
      ..moveTo(314 * s, 240 * s)
      ..lineTo(354 * s, 274 * s)
      ..lineTo(314 * s, 308 * s);
    canvas.drawPath(rightHead, arrowPaint);

    // Lower arrow pointing left
    canvas.drawLine(Offset(358 * s, 352 * s), Offset(160 * s, 352 * s), arrowPaint);
    final leftHead = Path()
      ..moveTo(198 * s, 318 * s)
      ..lineTo(158 * s, 352 * s)
      ..lineTo(198 * s, 386 * s);
    canvas.drawPath(leftHead, arrowPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
