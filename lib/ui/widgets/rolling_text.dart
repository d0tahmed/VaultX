import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme.dart';

/// Text that turns into place character by character, the way a row of number
/// wheels does, and turns back into dots when hidden.
class RollingText extends StatefulWidget {
  const RollingText({
    super.key,
    required this.text,
    required this.shown,
    this.style = Face.mono,
    this.semanticsLabel = 'Password hidden',
  });

  final String text;
  final bool shown;
  final TextStyle style;
  final String semanticsLabel;

  @override
  State<RollingText> createState() => _RollingTextState();
}

class _RollingTextState extends State<RollingText>
    with SingleTickerProviderStateMixin {
  static const String _wheel =
      'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789#%&*+=?@';

  /// Hidden text shows this many dots, so its length stays secret.
  static const int _dots = 12;

  late final _turn = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
    reverseDuration: const Duration(milliseconds: 160),
    value: widget.shown ? 1 : 0,
  );
  final _random = math.Random();
  late int _length = widget.text.length;

  @override
  void didUpdateWidget(RollingText old) {
    super.didUpdateWidget(old);
    if (widget.shown == old.shown && widget.text == old.text) return;
    if (widget.shown) _length = widget.text.length;
    if (context.reduceMotion) {
      _turn.value = widget.shown ? 1 : 0;
    } else if (widget.shown) {
      _turn.forward(from: 0);
    } else {
      _turn.reverse();
    }
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  String _frame(double t) {
    if (!widget.shown) return '•' * (_dots + ((_length - _dots) * t).round());
    if (t == 1) return widget.text;
    final text = widget.text.characters.toList();
    // Each wheel stops a little after the one before it.
    final settled = (t * (text.length + 3) - 3).ceil();
    return [
      for (final (at, character) in text.indexed)
        if (at < settled || character == ' ' || character == '\n')
          character
        else
          _wheel[_random.nextInt(_wheel.length)],
    ].join();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: widget.shown ? widget.text : widget.semanticsLabel,
    excludeSemantics: true,
    child: RepaintBoundary(
      child: AnimatedBuilder(
        animation: _turn,
        builder: (context, _) => Text(_frame(_turn.value), style: widget.style),
      ),
    ),
  );
}
