import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/vault_document.dart';
import '../../services/password_strength.dart';
import '../theme.dart';

/// Every password as one pin of a lock, weakest first. Pins that do not reach
/// the lower line are the ones to change.
class PinChart extends StatefulWidget {
  const PinChart({super.key, required this.entries, required this.onOpen});

  /// Sorted by strength, weakest first.
  final List<Entry> entries;
  final ValueChanged<Entry> onOpen;

  @override
  State<PinChart> createState() => _PinChartState();
}

class _PinChartState extends State<PinChart>
    with SingleTickerProviderStateMixin {
  static const double _height = 168;

  late final _rise = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
  );
  int? _picked;
  double _pitch = _minPitch;

  static const double _minPitch = 14;
  static const double _maxPitch = 30;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_rise.isDismissed) {
      context.reduceMotion ? _rise.value = 1 : _rise.forward();
    }
  }

  @override
  void didUpdateWidget(PinChart old) {
    super.didUpdateWidget(old);
    if ((_picked ?? 0) >= widget.entries.length) _picked = null;
  }

  @override
  void dispose() {
    _rise.dispose();
    super.dispose();
  }

  void _pick(double x) {
    final at = ((x - _PinPainter.inset) / _pitch).floor();
    if (at < 0 || at >= widget.entries.length || at == _picked) return;
    HapticFeedback.selectionClick();
    setState(() => _picked = at);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final entries = widget.entries;
    final picked = _picked == null ? null : entries[_picked!];
    final weak = entries
        .where((e) => PasswordStrength.of(e.strength) == Strength.weak)
        .length;
    return Semantics(
      label:
          'Strength of ${entries.length} passwords. $weak are weak and listed '
          'below.',
      container: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ColoredBox(
            color: p.plate,
            child: LayoutBuilder(
              builder: (context, box) {
                _pitch =
                    ((box.maxWidth - _PinPainter.inset * 2) / entries.length)
                        .clamp(_minPitch, _maxPitch);
                final content = entries.length * _pitch + _PinPainter.inset * 2;
                final width = content > box.maxWidth ? content : box.maxWidth;
                return Stack(
                  children: [
                    CustomPaint(
                      size: Size(box.maxWidth, _height),
                      painter: _LinesPainter(p),
                    ),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTapDown: (details) => _pick(details.localPosition.dx),
                        child: RepaintBoundary(
                          child: CustomPaint(
                            size: Size(width, _height),
                            painter: _PinPainter(
                              entries: entries,
                              picked: _picked,
                              rise: _rise,
                              pitch: _pitch,
                              palette: p,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          SizedBox(
            height: 56,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(kGutter, 0, 8, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      picked?.title ??
                          'Weakest on the left. Tap a pin to see which login '
                              'it is.',
                      style: picked == null
                          ? Face.small.copyWith(color: p.inkSoft)
                          : Face.strong,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (picked != null)
                    TextButton(
                      onPressed: () => widget.onOpen(picked),
                      child: const Text('Open'),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Guesses, as a power of ten, at the top edge of the chart.
const double _top = 26;

double _yOf(double magnitude, Size size) =>
    size.height * (1 - (magnitude / _top).clamp(0.02, 0.98));

class _LinesPainter extends CustomPainter {
  const _LinesPainter(this.palette);
  final Palette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..color = palette.line
      ..strokeWidth = 1;
    for (final (at, label, offset) in [
      (PasswordStrength.strongFrom, 'strong above', -17.0),
      (PasswordStrength.weakBelow, 'weak below', 5.0),
    ]) {
      final y = _yOf(at, size);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), pen);
      final text = TextPainter(
        text: TextSpan(
          text: label,
          style: Face.numeral.copyWith(color: palette.inkSoft),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      text
        ..paint(canvas, Offset(size.width - text.width - 10, y + offset))
        ..dispose();
    }
  }

  @override
  bool shouldRepaint(_LinesPainter old) => old.palette != palette;
}

class _PinPainter extends CustomPainter {
  _PinPainter({
    required this.entries,
    required this.picked,
    required this.rise,
    required this.pitch,
    required this.palette,
  }) : super(repaint: rise);

  static const double inset = kGutter;

  final List<Entry> entries;
  final int? picked;
  final Animation<double> rise;
  final double pitch;
  final Palette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final width = (pitch - 4).clamp(9.0, 20.0);
    final pen = Paint();
    final count = entries.length;
    for (final (index, entry) in entries.indexed) {
      // Pins settle from left to right.
      final from = count < 2 ? 0.0 : index / count * 0.5;
      final up = Curves.easeOutCubic.transform(
        ((rise.value - from) / 0.5).clamp(0, 1),
      );
      final top = size.height - (size.height - _yOf(entry.strength, size)) * up;
      final left = inset + index * pitch + (pitch - width) / 2;
      final weak = PasswordStrength.of(entry.strength) == Strength.weak;
      pen.color = weak ? palette.stop : palette.inkSoft;
      canvas.drawRRect(
        RRect.fromLTRBAndCorners(
          left,
          top,
          left + width,
          size.height,
          topLeft: const Radius.circular(4),
          topRight: const Radius.circular(4),
        ),
        pen,
      );
      if (index == picked) {
        canvas.drawRRect(
          RRect.fromLTRBAndCorners(
            left - 1.5,
            top - 1.5,
            left + width + 1.5,
            size.height + 2,
            topLeft: const Radius.circular(5),
            topRight: const Radius.circular(5),
          ),
          Paint()
            ..color = palette.index
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_PinPainter old) =>
      old.entries != entries || old.picked != picked || old.palette != palette;
}
