import 'package:material_ui/material_ui.dart';

/// Geometric LanBeam emblem matching Desktop & Web interfaces.
class LanBeamLogo extends StatelessWidget {
  const LanBeamLogo({super.key, this.size = 32});

  final double size;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: accent,
        borderRadius: BorderRadius.circular(size * 0.27),
      ),
      child: CustomPaint(
        painter: _BeamMarkPainter(),
      ),
    );
  }
}

class _BeamMarkPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width * 0.08
      ..strokeJoin = StrokeJoin.round;

    final path = Path()
      ..moveTo(size.width * 0.5, size.height * 0.25)
      ..lineTo(size.width * 0.76, size.height * 0.72)
      ..lineTo(size.width * 0.24, size.height * 0.72)
      ..close();

    canvas.drawPath(path, stroke);

    final dot = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;
    canvas.drawCircle(
      Offset(size.width * 0.5, size.height * 0.58),
      size.width * 0.068,
      dot,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
