// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Original vector emblem for SHEBA (Future Observation Lens).
final class ShebaLensMark extends StatelessWidget {
  const ShebaLensMark({
    super.key,
    this.size = 36,
    this.color,
  });

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final strokeColor = color ?? Theme.of(context).colorScheme.primary;
    return Semantics(
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: size,
        child: CustomPaint(
          painter: _ShebaLensPainter(strokeColor),
        ),
      ),
    );
  }
}

final class _ShebaLensPainter extends CustomPainter {
  const _ShebaLensPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = math.min(size.width, size.height) / 48.0;
    final dx = (size.width - 48.0 * scale) / 2.0;
    final dy = (size.height - 48.0 * scale) / 2.0;

    canvas.save();
    canvas.translate(dx, dy);
    canvas.scale(scale, scale);

    final strokePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.1
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    // Outer eye/lens contour.
    final eyePath = Path()
      ..moveTo(2, 24)
      ..cubicTo(13, 9, 34, 9, 46, 24)
      ..cubicTo(34, 39, 13, 39, 2, 24)
      ..close();
    canvas.drawPath(eyePath, strokePaint);

    // Tilted orbital ring (33 degrees).
    canvas.save();
    canvas.translate(24, 24);
    canvas.rotate(33.0 * math.pi / 180.0);
    canvas.drawOval(
      Rect.fromCenter(center: Offset.zero, width: 24, height: 38),
      strokePaint,
    );
    canvas.restore();

    // Central 4-point starflare.
    final starPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    final starPath = Path()
      ..moveTo(24, 12)
      ..lineTo(26.7, 21.3)
      ..lineTo(35, 24)
      ..lineTo(26.7, 26.7)
      ..lineTo(24, 36)
      ..lineTo(21.3, 26.7)
      ..lineTo(13, 24)
      ..lineTo(21.3, 21.3)
      ..close();
    canvas.drawPath(starPath, starPaint);

    canvas.restore();
  }

  @override
  bool shouldRepaint(_ShebaLensPainter oldDelegate) =>
      oldDelegate.color != color;
}
