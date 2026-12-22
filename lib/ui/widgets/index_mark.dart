import 'package:flutter/rendering.dart';

/// The yellow index of the dial, pointing down with its tip at [tip].
void paintIndexMark(Canvas canvas, Offset tip, Color color, {double size = 9}) {
  final half = size * 0.62;
  canvas.drawPath(
    Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(tip.dx - half, tip.dy - size * 0.85)
      ..lineTo(tip.dx - half, tip.dy - size * 1.5)
      ..lineTo(tip.dx + half, tip.dy - size * 1.5)
      ..lineTo(tip.dx + half, tip.dy - size * 0.85)
      ..close(),
    Paint()..color = color,
  );
}

void paintLabel(Canvas canvas, String text, Offset centre, TextStyle style) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
  )..layout();
  painter
    ..paint(canvas, centre - Offset(painter.width / 2, painter.height / 2))
    ..dispose();
}
