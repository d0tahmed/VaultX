import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme.dart';

/// A plate of twelve keys. Digits register as the finger lands, not as it
/// lifts, so fast typing never drops one.
class Keypad extends StatelessWidget {
  const Keypad({
    super.key,
    required this.onDigit,
    required this.onErase,
    this.onBiometrics,
    this.order,
    this.enabled = true,
  });

  final ValueChanged<int> onDigit;
  final VoidCallback onErase;

  /// Puts a fingerprint key in the bottom left corner.
  final VoidCallback? onBiometrics;

  /// Where each digit sits, if not in the usual places. Ten digits.
  final List<int>? order;
  final bool enabled;

  /// A comfortable height that still leaves room for the rest of the screen.
  static double heightOn(BuildContext context) =>
      (MediaQuery.sizeOf(context).height * 0.36).clamp(208, 288);

  static const List<int> _usual = [1, 2, 3, 4, 5, 6, 7, 8, 9, 0];

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final digits = order ?? _usual;
    Widget digit(int place) => _Key(
      label: '${digits[place]}',
      onDown: enabled ? () => onDigit(digits[place]) : null,
      child: Text('${digits[place]}', style: Face.key),
    );
    final keys = <Widget>[
      for (var place = 0; place < 9; place++) digit(place),
      if (onBiometrics case final open?)
        _Key(
          label: 'Unlock with fingerprint or face',
          onDown: enabled ? open : null,
          child: const Icon(Icons.fingerprint_sharp, size: 30),
        )
      else
        const SizedBox.expand(),
      digit(9),
      _Key(
        label: 'Delete last digit',
        onDown: enabled ? onErase : null,
        child: const Icon(Icons.backspace_sharp, size: 24),
      ),
    ];
    return AnimatedOpacity(
      opacity: enabled ? 1 : 0.45,
      duration: const Duration(milliseconds: 160),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: Border.all(color: p.line),
          borderRadius: BorderRadius.circular(8),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: ColoredBox(
            color: p.line,
            child: Column(
              children: [
                for (var row = 0; row < 4; row++) ...[
                  if (row > 0) const SizedBox(height: 1),
                  Expanded(
                    child: Row(
                      children: [
                        for (var column = 0; column < 3; column++) ...[
                          if (column > 0) const SizedBox(width: 1),
                          Expanded(
                            child: ColoredBox(
                              color: p.plate,
                              child: keys[row * 3 + column],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Key extends StatefulWidget {
  const _Key({required this.label, required this.onDown, required this.child});

  final String label;
  final VoidCallback? onDown;
  final Widget child;

  @override
  State<_Key> createState() => _KeyState();
}

class _KeyState extends State<_Key> with SingleTickerProviderStateMixin {
  late final _press = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 30),
    reverseDuration: const Duration(milliseconds: 220),
  );

  @override
  void dispose() {
    _press.dispose();
    super.dispose();
  }

  void _down() {
    final onDown = widget.onDown;
    if (onDown == null) return;
    HapticFeedback.selectionClick();
    _press.forward();
    onDown();
  }

  void _up() {
    if (!_press.isDismissed) _press.reverse(from: 1);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      button: true,
      enabled: widget.onDown != null,
      label: widget.label,
      onTap: widget.onDown,
      excludeSemantics: true,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (_) => _down(),
        onPointerUp: (_) => _up(),
        onPointerCancel: (_) => _up(),
        child: AnimatedBuilder(
          animation: _press,
          builder: (context, child) {
            final ink = Color.lerp(p.ink, p.onDial, _press.value)!;
            return ColoredBox(
              color: Color.lerp(p.plate, p.dial, _press.value)!,
              child: Center(
                child: IconTheme.merge(
                  data: IconThemeData(color: ink),
                  child: DefaultTextStyle.merge(
                    style: TextStyle(color: ink),
                    child: child!,
                  ),
                ),
              ),
            );
          },
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.3,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// One tick per digit, raised as it is typed.
class Tumblers extends StatefulWidget {
  const Tumblers({
    super.key,
    required this.typed,
    required this.length,
    this.refused = 0,
  });

  final int typed;

  /// Ticks to show, typed or not.
  final int length;

  /// Goes up by one with every wrong answer, which shakes the row.
  final int refused;

  @override
  State<Tumblers> createState() => _TumblersState();
}

class _TumblersState extends State<Tumblers> with TickerProviderStateMixin {
  late final _raise = AnimationController.unbounded(
    vsync: this,
    value: widget.typed.toDouble(),
  );
  late final _shake = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );

  @override
  void didUpdateWidget(Tumblers old) {
    super.didUpdateWidget(old);
    if (old.typed != widget.typed) {
      _raise.animateTo(
        widget.typed.toDouble(),
        duration: const Duration(milliseconds: 130),
        curve: Curves.easeOut,
      );
    }
    if (old.refused != widget.refused) _shake.forward(from: 0);
  }

  @override
  void dispose() {
    _raise.dispose();
    _shake.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: '${widget.typed} of ${widget.length} digits entered',
    child: RepaintBoundary(
      child: CustomPaint(
        size: const Size(double.infinity, 34),
        painter: _TumblerPainter(
          raise: _raise,
          shake: _shake,
          length: widget.length,
          still: context.reduceMotion,
          palette: context.palette,
        ),
      ),
    ),
  );
}

class _TumblerPainter extends CustomPainter {
  _TumblerPainter({
    required this.raise,
    required this.shake,
    required this.length,
    required this.still,
    required this.palette,
  }) : super(repaint: Listenable.merge([raise, shake]));

  final Animation<double> raise;
  final Animation<double> shake;
  final int length;
  final bool still;
  final Palette palette;

  @override
  void paint(Canvas canvas, Size size) {
    const gap = 20.0;
    final t = shake.value, shaking = shake.isAnimating;
    final sway = shaking && !still
        ? 9 * (1 - t) * (1 - t) * _wave(t * 3.5)
        : 0.0;
    final left = (size.width - gap * (length - 1)) / 2 + sway;
    final pen = Paint()..strokeCap = StrokeCap.butt;
    for (var i = 0; i < length; i++) {
      final up = (raise.value - i).clamp(0.0, 1.0);
      final rest = shaking
          ? Color.lerp(
              palette.stop,
              palette.inkSoft,
              Curves.easeIn.transform(t),
            )!
          : palette.inkSoft;
      pen
        ..color = Color.lerp(rest, palette.ink, up)!
        ..strokeWidth = 2 + 4 * up;
      final x = left + i * gap;
      canvas.drawLine(
        Offset(x, size.height),
        Offset(x, size.height - 11 - 17 * up),
        pen,
      );
    }
  }

  /// A triangle wave between -1 and 1, one cycle per unit.
  static double _wave(double t) {
    final f = t - t.floorToDouble();
    return f < 0.25
        ? f * 4
        : f < 0.75
        ? 2 - f * 4
        : f * 4 - 4;
  }

  @override
  bool shouldRepaint(_TumblerPainter old) =>
      old.length != length || old.palette != palette || old.still != still;
}
