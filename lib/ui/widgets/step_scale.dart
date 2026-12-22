import 'package:flutter/material.dart';

import '../theme.dart';
import 'index_mark.dart';

/// A ruler with the index at the current step.
class StepScale extends StatelessWidget {
  const StepScale({super.key, required this.step, required this.count});
  final int step;
  final int count;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Step ${step + 1} of $count',
    child: TweenAnimationBuilder(
      tween: Tween<double>(end: step.toDouble()),
      duration: context.reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 420),
      curve: Curves.easeOutBack,
      builder: (context, at, _) => CustomPaint(
        size: const Size(double.infinity, 28),
        painter: IndexScalePainter(
          at: at,
          stops: count,
          palette: context.palette,
          inset: 6,
        ),
      ),
    ),
  );
}

/// Ticks along the bottom edge, longer at each stop, and the index above one.
class IndexScalePainter extends CustomPainter {
  const IndexScalePainter({
    required this.at,
    required this.stops,
    required this.palette,
    this.inset = 0,
    this.between = 10,
    this.overrun = false,
  });

  final double at;
  final int stops;
  final Palette palette;
  final double inset;
  final int between;

  /// Lets the ticks run on past the first and last stop, edge to edge.
  final bool overrun;

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.width - inset * 2;
    final ticks = (stops - 1) * between;
    final pen = Paint()..strokeWidth = 1.5;
    final beyond = overrun ? (inset / (width / ticks)).floor() : 0;
    for (var i = -beyond; i <= ticks + beyond; i++) {
      final stop = i % between == 0 && i >= 0 && i <= ticks;
      final x = inset + width * i / ticks;
      pen.color = stop ? palette.ink : palette.line;
      canvas.drawLine(
        Offset(x, size.height),
        Offset(x, size.height - (stop ? 11 : 6)),
        pen,
      );
    }
    paintIndexMark(
      canvas,
      Offset(inset + width * at / (stops - 1), size.height - 12),
      palette.index,
    );
  }

  @override
  bool shouldRepaint(IndexScalePainter old) =>
      old.at != at || old.stops != stops || old.palette != palette;
}
