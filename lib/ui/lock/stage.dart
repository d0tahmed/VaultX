import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../state/vault_controller.dart';
import '../setup/setup_flow.dart';
import '../theme.dart';
import 'lock_door.dart';
import 'lock_screen.dart';
import 'recovery_screen.dart';

/// Holds the vault's content and the lock in front of it.
///
/// The content exists only while the vault is open. Locking takes the whole
/// navigator out of the tree, dialogs and sheets included, so nothing can be
/// left showing.
class Stage extends StatefulWidget {
  const Stage({super.key, required this.content});
  final Widget content;

  @override
  State<Stage> createState() => _StageState();
}

class _StageState extends State<Stage>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const Duration _swing = Duration(milliseconds: 820);
  static const Duration _fade = Duration(milliseconds: 260);

  late final VaultController _vault = context.read();
  final _driver = DoorDriver();
  final _doorKey = GlobalKey();
  final _lockNavigator = GlobalKey<NavigatorState>();
  late final _opening = AnimationController(vsync: this)
    ..addStatusListener((status) {
      if (status == AnimationStatus.completed) setState(() => _away = true);
    });

  /// The door's circle on screen, once it starts to open.
  Rect? _hole;
  bool _away = false;
  late Phase _phase = _vault.phase;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _vault.addListener(_changed);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _vault.removeListener(_changed);
    _opening.dispose();
    _driver.dispose();
    super.dispose();
  }

  /// Back, when no page of the vault's content wants it.
  @override
  Future<bool> didPopRoute() async =>
      !_away &&
      await (_lockNavigator.currentState?.maybePop() ?? Future.value(false));

  void _changed() {
    final phase = _vault.phase;
    if (phase == _phase) return;
    final before = _phase;
    _phase = phase;
    _lockNavigator.currentState?.popUntil((route) => route.isFirst);
    if (phase == Phase.open) {
      // Let the content build its first frame behind the closed door, so that
      // the work does not land in the middle of the animation.
      WidgetsBinding.instance.addPostFrameCallback((_) => _open(before));
    } else if (before == Phase.open) {
      ScaffoldMessenger.of(context).clearSnackBars();
      _opening.reset();
      _driver.rest();
      setState(() {
        _hole = null;
        _away = false;
      });
    }
  }

  void _open(Phase before) {
    if (!mounted || _phase != Phase.open) return;
    final box = _doorKey.currentContext?.findRenderObject();
    final swings =
        _driver.live &&
        box is RenderBox &&
        box.hasSize &&
        !context.reduceMotion;
    if (swings) {
      final area = box.localToGlobal(Offset.zero) & box.size;
      _driver.open();
      setState(
        () => _hole = Rect.fromCircle(
          center: area.center,
          radius: area.shortestSide * LockDoor.span / 2,
        ),
      );
    }
    _opening
      ..duration = swings ? _swing : _fade
      ..forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final phase = context.select((VaultController v) => v.phase);
    final veiled = context.select((VaultController v) => v.veiled);
    final open = phase == Phase.open;
    return ColoredBox(
      color: context.palette.ground,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (open)
            KeyedSubtree(
              key: const ValueKey('content'),
              child: AnimatedBuilder(
                animation: _opening,
                builder: (context, child) => Transform.scale(
                  scale: _away
                      ? 1
                      : 0.93 +
                            0.07 *
                                const Interval(
                                  0.45,
                                  1,
                                  curve: Curves.easeOutCubic,
                                ).transform(_opening.value),
                  child: child,
                ),
                child: widget.content,
              ),
            ),
          if (open && veiled)
            ColoredBox(
              key: const ValueKey('veil'),
              color: context.palette.ground,
            ),
          if (!open || !_away)
            KeyedSubtree(
              key: const ValueKey('lock'),
              child: IgnorePointer(
                ignoring: open,
                child: _LockLayer(
                  opening: _opening,
                  hole: _hole,
                  child: _lock(),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // The app's own navigator already has the one hero controller there is.
  Widget _lock() => HeroControllerScope.none(
    child: Navigator(
      key: _lockNavigator,
      onGenerateRoute: (settings) => PageRouteBuilder<void>(
        settings: settings,
        opaque: false,
        pageBuilder: (context, _, _) =>
            _LockContent(driver: _driver, doorKey: _doorKey, opening: _opening),
      ),
    ),
  );
}

/// Picks the screen that stands in front of the content.
class _LockContent extends StatefulWidget {
  const _LockContent({
    required this.driver,
    required this.doorKey,
    required this.opening,
  });

  final DoorDriver driver;
  final GlobalKey doorKey;
  final Animation<double> opening;

  @override
  State<_LockContent> createState() => _LockContentState();
}

class _LockContentState extends State<_LockContent> {
  Phase _shown = Phase.starting;

  @override
  Widget build(BuildContext context) {
    final phase = context.select((VaultController v) => v.phase);
    // While the door opens, keep showing what it opens from.
    if (phase != Phase.open) _shown = phase;
    return Material(
      type: MaterialType.transparency,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 180),
        child: KeyedSubtree(
          key: ValueKey(_shown),
          child: switch (_shown) {
            Phase.starting || Phase.open => const SizedBox.expand(),
            Phase.setup => const SetupFlow(),
            Phase.legacy => const LegacyScreen(),
            Phase.locked => LockScreen(
              driver: widget.driver,
              doorKey: widget.doorKey,
              opening: widget.opening,
            ),
            Phase.recovery => const RecoveryScreen(lastResort: true),
            Phase.newSecret => const NewSecretScreen(),
            Phase.refused => const RefusedScreen(),
            Phase.broken => const BrokenScreen(),
          },
        ),
      ),
    );
  }
}

/// Paints the ground with a hole where the door was, then moves through it.
class _LockLayer extends StatelessWidget {
  const _LockLayer({
    required this.opening,
    required this.hole,
    required this.child,
  });

  final Animation<double> opening;
  final Rect? hole;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ground = context.palette.ground;
    return AnimatedBuilder(
      animation: opening,
      builder: (context, child) {
        final t = opening.value;
        final hole = this.hole;
        if (hole == null) {
          return Opacity(
            opacity: 1 - Curves.easeOut.transform(t),
            child: ColoredBox(color: ground, child: child),
          );
        }
        final screen = MediaQuery.sizeOf(context);
        // Far enough that the corner furthest from the door is inside it.
        final reach = math.max(
          (hole.center - Offset.zero).distance,
          math.max(
            (hole.center - Offset(screen.width, screen.height)).distance,
            math.max(
              (hole.center - Offset(0, screen.height)).distance,
              (hole.center - Offset(screen.width, 0)).distance,
            ),
          ),
        );
        final through = const Interval(
          0.5,
          1,
          curve: Curves.easeInCubic,
        ).transform(t);
        return Transform.scale(
          scale: 1 + (reach / (hole.width / 2) * 1.05 - 1) * through,
          origin: hole.center - screen.center(Offset.zero),
          child: CustomPaint(
            painter: _GroundPainter(color: ground, hole: hole),
            child: child,
          ),
        );
      },
      child: child,
    );
  }
}

class _GroundPainter extends CustomPainter {
  const _GroundPainter({required this.color, required this.hole});
  final Color color;
  final Rect hole;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawPath(
    Path()
      ..fillType = PathFillType.evenOdd
      ..addRect((Offset.zero & size).inflate(2))
      ..addOval(hole),
    Paint()..color = color,
  );

  @override
  bool shouldRepaint(_GroundPainter old) =>
      old.color != color || old.hole != hole;
}
