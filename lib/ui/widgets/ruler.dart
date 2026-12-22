import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/password_strength.dart';
import '../theme.dart';
import 'index_mark.dart';

/// Picks a whole number by sliding a ruler under a fixed index.
class RulerPicker extends StatefulWidget {
  const RulerPicker({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.major = 8,
  });

  final String label;
  final int value;
  final int min;
  final int max;

  /// Numbered every [major] steps.
  final int major;
  final ValueChanged<int> onChanged;

  @override
  State<RulerPicker> createState() => _RulerPickerState();
}

class _RulerPickerState extends State<RulerPicker>
    with SingleTickerProviderStateMixin {
  static const double _step = 13;

  late final _position = AnimationController.unbounded(
    vsync: this,
    value: widget.value.toDouble(),
  )..addListener(_moved);
  late int _reported = widget.value;

  @override
  void didUpdateWidget(RulerPicker old) {
    super.didUpdateWidget(old);
    if (widget.value != _reported) {
      _reported = widget.value;
      _position.value = widget.value.toDouble();
    }
  }

  @override
  void dispose() {
    _position.dispose();
    super.dispose();
  }

  double _clamp(double value) =>
      value.clamp(widget.min.toDouble(), widget.max.toDouble());

  void _moved() {
    final value = _clamp(_position.value).round();
    if (value == _reported) return;
    _reported = value;
    HapticFeedback.selectionClick();
    widget.onChanged(value);
  }

  void _glide(double target) => _position.animateTo(
    _clamp(target).roundToDouble(),
    duration: const Duration(milliseconds: 280),
    curve: Curves.easeOutCubic,
  );

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      slider: true,
      label: widget.label,
      value: '${widget.value}',
      increasedValue: '${widget.value + 1}',
      decreasedValue: '${widget.value - 1}',
      onIncrease: () => _glide(_position.value + 1),
      onDecrease: () => _glide(_position.value - 1),
      child: LayoutBuilder(
        builder: (context, box) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (details) => _glide(
            _position.value +
                (details.localPosition.dx - box.maxWidth / 2) / _step,
          ),
          onHorizontalDragUpdate: (details) => _position.value = _clamp(
            _position.value - details.delta.dx / _step,
          ),
          onHorizontalDragEnd: (details) => _glide(
            _position.value -
                details.velocity.pixelsPerSecond.dx * 0.14 / _step,
          ),
          child: RepaintBoundary(
            child: CustomPaint(
              size: Size(box.maxWidth, 72),
              painter: _RulerPainter(
                position: _position,
                min: widget.min,
                max: widget.max,
                major: widget.major,
                step: _step,
                palette: p,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RulerPainter extends CustomPainter {
  _RulerPainter({
    required this.position,
    required this.min,
    required this.max,
    required this.major,
    required this.step,
    required this.palette,
  }) : super(repaint: position);

  final Animation<double> position;
  final int min, max, major;
  final double step;
  final Palette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final plate = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(kRadius),
    );
    canvas
      ..save()
      ..clipRRect(plate)
      ..drawRRect(plate, Paint()..color = palette.dial);
    final middle = size.width / 2;
    final reach = (middle / step).ceil() + 1;
    final at = position.value;
    final pen = Paint()..strokeWidth = 1.5;
    for (
      var i = (at - reach).floor().clamp(min, max);
      i <= (at + reach).ceil().clamp(min, max);
      i++
    ) {
      final x = middle + (i - at) * step;
      final long = i % major == 0, half = i % (major ~/ 2) == 0;
      pen.color = palette.onDial.withValues(alpha: long ? 0.95 : 0.55);
      canvas.drawLine(
        Offset(x, 18),
        Offset(
          x,
          long
              ? 36
              : half
              ? 31
              : 27,
        ),
        pen,
      );
      if (long) {
        paintLabel(
          canvas,
          '$i',
          Offset(x, 50),
          Face.numeral.copyWith(color: palette.onDial, fontSize: 15),
        );
      }
    }
    paintIndexMark(canvas, Offset(middle, 16), palette.index, size: 10);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_RulerPainter old) =>
      old.palette != palette || old.min != min || old.max != max;
}

/// Shows where a password stands between "guessed at once" and "hopeless".
class StrengthScale extends StatelessWidget {
  const StrengthScale({super.key, required this.magnitude});

  /// Estimated guesses, as a power of ten.
  final double magnitude;

  static const double _end = 24;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final strength = PasswordStrength.of(magnitude);
    final (word, color) = switch (strength) {
      Strength.weak => ('Weak', p.stop),
      Strength.fair => ('Fair', p.ink),
      Strength.strong => ('Strong', p.go),
    };
    return Semantics(
      label: 'Strength: $word. ${timeToGuess(magnitude)}',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TweenAnimationBuilder(
            tween: Tween<double>(end: (magnitude / _end).clamp(0, 1)),
            duration: context.reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 380),
            curve: Curves.easeOutCubic,
            builder: (context, share, _) => CustomPaint(
              size: const Size(double.infinity, 30),
              painter: _ScalePainter(share: share, color: color, palette: p),
            ),
          ),
          const SizedBox(height: 8),
          Text.rich(
            TextSpan(
              text: '$word. ',
              style: Face.strong.copyWith(color: color),
              children: [
                TextSpan(
                  text: timeToGuess(magnitude),
                  style: Face.body.copyWith(color: p.ink),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// How long ten billion guesses a second would need, in words.
  static String timeToGuess(double magnitude) {
    final seconds = magnitude - 10;
    if (seconds < 0) return 'A fast computer guesses it in under a second.';
    if (seconds > 17.5) return 'Guessing it would outlast the sun.';
    const units = [
      ('second', 0.0),
      ('minute', 1.778),
      ('hour', 3.556),
      ('day', 4.937),
      ('year', 7.499),
      ('thousand years', 10.499),
      ('million years', 13.499),
      ('billion years', 16.499),
    ];
    final (name, size) = units.lastWhere((unit) => unit.$2 <= seconds);
    final count = math.pow(10, seconds - size).round();
    final plural = name.endsWith('years') || count == 1 ? '' : 's';
    return 'A fast computer needs about $count $name$plural to guess it.';
  }
}

class _ScalePainter extends CustomPainter {
  const _ScalePainter({
    required this.share,
    required this.color,
    required this.palette,
  });

  final double share;
  final Color color;
  final Palette palette;

  @override
  void paint(Canvas canvas, Size size) {
    const ticks = 48, inset = 7.0;
    final width = size.width - inset * 2;
    final pen = Paint()..strokeWidth = 2;
    for (var i = 0; i <= ticks; i++) {
      final at = i / ticks;
      final x = inset + at * width;
      pen.color = at <= share + 1e-6 ? color : palette.line;
      canvas.drawLine(
        Offset(x, size.height),
        Offset(x, size.height - (i % 8 == 0 ? 14 : 9)),
        pen,
      );
    }
    paintIndexMark(
      canvas,
      Offset(inset + share * width, size.height - 15),
      palette.index,
    );
  }

  @override
  bool shouldRepaint(_ScalePainter old) =>
      old.share != share || old.color != color || old.palette != palette;
}
