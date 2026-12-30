import 'package:material_ui/material_ui.dart';

import '../services/qr_encoder.dart';

/// Crisp, high-contrast QR code widget rendered natively via CustomPainter.
class QrCodeView extends StatelessWidget {
  const QrCodeView({
    super.key,
    required this.data,
    this.size = 216,
    this.quietZoneModules = 3,
  });

  final String data;
  final double size;
  final int quietZoneModules;

  @override
  Widget build(BuildContext context) {
    QrMatrix? matrix;
    try {
      matrix = QrEncoder.encode(data);
    } catch (_) {
      matrix = null;
    }

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: Theme.of(context).colorScheme.outlineVariant,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: matrix == null
          ? const Center(child: Icon(Icons.qr_code_2_rounded, size: 64, color: Colors.black54))
          : CustomPaint(
              size: Size.square(size),
              painter: _QrPainter(
                matrix: matrix,
                quietZoneModules: quietZoneModules,
              ),
            ),
    );
  }
}

class _QrPainter extends CustomPainter {
  const _QrPainter({
    required this.matrix,
    required this.quietZoneModules,
  });

  final QrMatrix matrix;
  final int quietZoneModules;

  @override
  void paint(Canvas canvas, Size size) {
    final bg = Paint()..color = Colors.white;
    canvas.drawRect(Offset.zero & size, bg);

    final totalModules = matrix.size + quietZoneModules * 2;
    final cell = size.shortestSide / totalModules;
    final offsetX = (size.width - cell * totalModules) / 2;
    final offsetY = (size.height - cell * totalModules) / 2;

    final dark = Paint()
      ..color = const Color(0xFF111214)
      ..isAntiAlias = false;

    for (int r = 0; r < matrix.size; r++) {
      final row = matrix.modules[r];
      for (int c = 0; c < matrix.size; c++) {
        if (row[c] == 1) {
          final left = offsetX + (c + quietZoneModules) * cell;
          final top = offsetY + (r + quietZoneModules) * cell;
          // Tiny 0.2px overlap prevents hairline anti-alias gaps on fractional DPI screens
          canvas.drawRect(
            Rect.fromLTWH(left, top, cell + 0.2, cell + 0.2),
            dark,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _QrPainter oldDelegate) {
    return oldDelegate.matrix != matrix ||
        oldDelegate.quietZoneModules != quietZoneModules;
  }
}
