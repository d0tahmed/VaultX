import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme.dart';

/// Moves the lock without telling it anything about the PIN.
class DoorDriver extends ChangeNotifier {
  MethodChannel? _channel;
  int _refusals = 0;

  /// True once the 3D scene is on screen.
  bool get live => _channel != null;

  void press() => _send('press');
  void erase() => _send('erase');
  void work() => _send('work');
  void open() => _send('open');
  void rest() => _send('rest');

  void refuse() {
    _send('refuse');
    _refusals++;
    notifyListeners();
  }

  void _send(String command) => _channel?.invokeMethod<void>(command);

  void _attach(MethodChannel? channel) {
    if (_channel == channel) return;
    _channel = channel;
    notifyListeners();
  }
}

/// The vault door: three.js on Android, a rendering of the same scene while
/// that loads, when it is turned off and everywhere else.
class LockDoor extends StatefulWidget {
  const LockDoor({super.key, required this.driver, required this.live});

  final DoorDriver driver;
  final bool live;

  /// Share of the box's shorter side that the door fills. `DOOR_SPAN` in
  /// tool/dial/src/dial.js has to say the same.
  static const double span = 0.84;

  static ImageProvider still(Brightness brightness) => AssetImage(
    brightness == Brightness.dark
        ? 'assets/dial/still_dark.webp'
        : 'assets/dial/still_light.webp',
  );

  @override
  State<LockDoor> createState() => _LockDoorState();
}

class _LockDoorState extends State<LockDoor>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _shake;
  MethodChannel? _channel;
  bool _ready = false;
  bool _gone = false;
  int _refusals = 0;

  @override
  void initState() {
    super.initState();
    _shake = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    );
    WidgetsBinding.instance.addObserver(this);
    widget.driver.addListener(_moved);
    _refusals = widget.driver._refusals;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.driver.removeListener(_moved);
    // The driver may be told to forget a channel while widgets are torn down,
    // when nobody may rebuild.
    if (widget.driver._channel == _channel) widget.driver._channel = null;
    _channel?.setMethodCallHandler(null);
    _shake.dispose();
    super.dispose();
  }

  void _moved() {
    if (_refusals == widget.driver._refusals) return;
    _refusals = widget.driver._refusals;
    if (!_ready && !context.reduceMotion) _shake.forward(from: 0);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final command = switch (state) {
      AppLifecycleState.hidden => 'pause',
      AppLifecycleState.resumed => 'resume',
      _ => null,
    };
    if (command != null) unawaited(_channel?.invokeMethod<void>(command));
  }

  void _created(int id) {
    // A second view means the theme changed; wait for its first frame too.
    if (_ready) setState(() => _ready = false);
    _channel = MethodChannel('vaultx/dial/$id')
      ..setMethodCallHandler((call) async {
        if (!mounted) return;
        switch (call.method) {
          case 'ready':
            setState(() => _ready = true);
            widget.driver._attach(_channel);
          case 'gone':
            setState(() => _gone = true);
            _ready = false;
            widget.driver._attach(null);
        }
      });
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final live =
        widget.live &&
        !_gone &&
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android;
    return ExcludeSemantics(
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (!live || !_ready)
            AnimatedBuilder(
              animation: _shake,
              builder: (context, child) => Transform.rotate(
                angle: _shake.isAnimating
                    ? math.sin(_shake.value * math.pi * 7) *
                          math.pow(1 - _shake.value, 2) *
                          0.05
                    : 0,
                child: child,
              ),
              child: Image(
                image: LockDoor.still(brightness),
                fit: BoxFit.contain,
                filterQuality: FilterQuality.medium,
              ),
            ),
          if (live)
            // Rebuilt when the theme changes, since the scene is lit for one.
            KeyedSubtree(
              key: ValueKey(brightness),
              child: IgnorePointer(
                child: Opacity(
                  // Never quite zero, or the view would not be drawn at all.
                  opacity: _ready ? 1 : 0.004,
                  child: AndroidView(
                    viewType: 'vaultx/dial',
                    creationParams: brightness.name,
                    creationParamsCodec: const StandardMessageCodec(),
                    onPlatformViewCreated: _created,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
