import 'package:flutter/material.dart';

/// Three stacked layers, the Stock tab's icon.
///
/// Drawn in code because Flutter's built-in "layers" icon only has two.
/// It reads its colour and size from the surrounding IconTheme, so the
/// tab bar colours it exactly like the other icons (plum when selected,
/// grey when not) without being told.
class StockIcon extends StatelessWidget {
  const StockIcon({super.key, this.filled = false});

  /// The selected tab's version: the top layer filled in, the way the
  /// other tabs swap an outlined icon for a solid one.
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final size = theme.size ?? 24;
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(painter: _LayersPainter(color: theme.color ?? Colors.black, filled: filled)),
    );
  }
}

class _LayersPainter extends CustomPainter {
  const _LayersPainter({required this.color, required this.filled});

  final Color color;
  final bool filled;

  @override
  void paint(Canvas canvas, Size size) {
    // Drawn on a 24-unit grid like Material icons, then scaled.
    canvas.scale(size.width / 24);
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.9
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;

    final top = Path()
      ..moveTo(12, 3)
      ..lineTo(21, 7.5)
      ..lineTo(12, 12)
      ..lineTo(3, 7.5)
      ..close();
    if (filled) canvas.drawPath(top, Paint()..color = color);
    canvas.drawPath(top, stroke);

    // The two lower layers: open chevrons under the top one.
    for (final y in [12.0, 16.5]) {
      canvas.drawPath(
        Path()
          ..moveTo(3, y)
          ..lineTo(12, y + 4.5)
          ..lineTo(21, y),
        stroke,
      );
    }
  }

  @override
  bool shouldRepaint(_LayersPainter old) => old.color != color || old.filled != filled;
}