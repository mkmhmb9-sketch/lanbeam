import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Unified 45-degree LanBeam brand emblem matching Desktop, Web, and Adaptive Icons.
class LanBeamLogo extends StatelessWidget {
  const LanBeamLogo({super.key, this.size = 32});

  final double size;

  @override
  Widget build(BuildContext context) {
    final radius = size * 0.23;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF275AD0), Color(0xFF173A8C)],
        ),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.16),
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

    canvas.save();
    canvas.translate(256 * s, 256 * s);
    canvas.rotate(-math.pi / 4);
    canvas.translate(-256 * s, -256 * s);

    // Symmetric outer signal arcs (r = 148, centered at (256, 256))
    final arcPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.38)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 20 * s
      ..strokeCap = StrokeCap.round;

    final arcRect = Rect.fromCircle(center: Offset(256 * s, 256 * s), radius: 148 * s);
    // Top arc (from -150 deg to -30 deg => start -5*pi/6, sweep 2*pi/3)
    canvas.drawArc(arcRect, -5 * math.pi / 6, 2 * math.pi / 3, false, arcPaint);
    // Bottom arc (from 30 deg to 150 deg => start pi/6, sweep 2*pi/3)
    canvas.drawArc(arcRect, math.pi / 6, 2 * math.pi / 3, false, arcPaint);

    // Bold opposing transfer arrows
    final arrowPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 30 * s
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // Upper arrow pointing right
    canvas.drawLine(Offset(166 * s, 212 * s), Offset(342 * s, 212 * s), arrowPaint);
    final rightHead = Path()
      ..moveTo(296 * s, 170 * s)
      ..lineTo(346 * s, 212 * s)
      ..lineTo(296 * s, 254 * s);
    canvas.drawPath(rightHead, arrowPaint);

    // Lower arrow pointing left
    canvas.drawLine(Offset(346 * s, 300 * s), Offset(170 * s, 300 * s), arrowPaint);
    final leftHead = Path()
      ..moveTo(216 * s, 258 * s)
      ..lineTo(166 * s, 300 * s)
      ..lineTo(216 * s, 342 * s);
    canvas.drawPath(leftHead, arrowPaint);

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
