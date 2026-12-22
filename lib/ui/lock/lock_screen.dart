import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../crypto/pin_lock.dart';
import '../../platform/device.dart';
import '../../state/vault_controller.dart';
import '../messages.dart';
import '../theme.dart';
import '../widgets/controls.dart';
import 'keypad.dart';
import 'lock_door.dart';
import 'recovery_screen.dart';

class LockScreen extends StatefulWidget {
  const LockScreen({
    super.key,
    required this.driver,
    required this.doorKey,
    required this.opening,
  });

  final DoorDriver driver;
  final GlobalKey doorKey;

  /// Runs while the door opens; everything but the door fades with it.
  final Animation<double> opening;

  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> with WidgetsBindingObserver {
  late final VaultController _vault = context.read();
  final _passphrase = TextEditingController();
  String _typed = '';
  int _refused = 0;
  String? _message;
  bool _bad = false;
  Timer? _countdown;
  List<int>? _order;
  bool _wasAway = false;

  bool get _usesPin => _vault.lockState?.kind != SecretKind.passphrase;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _shuffle();
    _watchWait();
    // On a cold start the prompt comes up by itself. After locking while in
    // use it does not, because then nobody asked to get back in.
    if (_vault.visit == 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _biometrics());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _countdown?.cancel();
    _passphrase.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && !_vault.working) _wasAway = true;
    if (state == AppLifecycleState.resumed && _wasAway) {
      _wasAway = false;
      _biometrics();
    }
  }

  void _shuffle() => _order = _vault.preferences.shuffleKeypad
      ? (List.generate(10, (digit) => digit)..shuffle(math.Random.secure()))
      : null;

  void _watchWait() {
    _countdown?.cancel();
    if (_vault.waitLeft == Duration.zero) return;
    _countdown = Timer.periodic(const Duration(milliseconds: 250), (timer) {
      if (_vault.waitLeft == Duration.zero) {
        timer.cancel();
        _message = null;
        _bad = false;
      }
      setState(() {});
    });
  }

  bool get _hasBiometrics =>
      _vault.biometricsReady && _vault.lockState?.biometrics != null;

  Future<void> _biometrics() async {
    if (!mounted || !_hasBiometrics || _vault.working) return;
    _show(await _vault.unlockWithBiometrics());
  }

  void _digit(int digit) {
    if (_vault.working || _vault.waitLeft > Duration.zero) return;
    final length = _vault.lockState?.pinLength ?? 6;
    if (_typed.length >= length) return;
    widget.driver.press();
    setState(() {
      _typed += '$digit';
      _message = null;
      _bad = false;
    });
    if (_typed.length == length) _submit(_typed);
  }

  void _erase() {
    if (_typed.isEmpty || _vault.working) return;
    widget.driver.erase();
    setState(() => _typed = _typed.substring(0, _typed.length - 1));
  }

  Future<void> _submit(String secret) async {
    if (secret.isEmpty) return;
    widget.driver.work();
    _show(await _vault.unlock(secret));
  }

  void _show(UnlockResult result) {
    if (!mounted || result == UnlockResult.opened) return;
    if (result == UnlockResult.wrong) {
      widget.driver.refuse();
      _refused++;
      _shuffle();
    } else {
      widget.driver.rest();
    }
    final left = _vault.lockState?.attemptsLeft ?? 0;
    final erases = _vault.preferences.eraseWhenExhausted;
    final secret = _usesPin ? 'PIN' : 'passphrase';
    setState(() {
      _typed = '';
      _passphrase.clear();
      _bad = result == UnlockResult.wrong || result == UnlockResult.failed;
      _message = switch (result) {
        UnlockResult.wrong when left <= 3 && erases =>
          'Wrong $secret. ${tries(left)} left before the vault is erased.',
        UnlockResult.wrong => 'Wrong $secret. ${tries(left)} left.',
        UnlockResult.pinDue => 'Once a week your $secret is needed.',
        UnlockResult.biometricsChanged =>
          'The fingerprints or faces on this phone changed. Enter your $secret, '
              'then turn biometrics on again in Settings.',
        UnlockResult.biometricsLockedOut =>
          'Too many mismatches. Enter your $secret.',
        UnlockResult.unavailable =>
          'The phone\'s keystore did not answer. Try again.',
        UnlockResult.failed => 'Something went wrong. ${tries(left)} left.',
        _ => null,
      };
    });
    _watchWait();
  }

  void _forgot() => Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => const RecoveryScreen()));

  @override
  Widget build(BuildContext context) {
    final vault = context.watch<VaultController>();
    final p = context.palette;
    final waiting = vault.waitLeft > Duration.zero;
    final ready = !waiting && !vault.working;
    final warnings = vault.hazards.difference({Hazard.emulator});

    final door = LockDoor(
      key: widget.doorKey,
      driver: widget.driver,
      live: vault.preferences.liveDial,
    );
    final prompt = Semantics(
      liveRegion: true,
      child: Text(
        waiting
            ? '${_bad && _message != null ? '$_message ' : ''}'
                  'Next try in ${clock(vault.waitLeft)}'
            : _message ??
                  (_usesPin ? 'Enter your PIN' : 'Enter your passphrase'),
        textAlign: TextAlign.center,
        style: Face.strong.copyWith(color: _bad ? p.stop : p.ink),
      ),
    );
    final forgot = TextButton(
      onPressed: _forgot,
      child: Text(_usesPin ? 'Forgot PIN' : 'Forgot passphrase'),
    );

    final controls = _usesPin
        ? <Widget>[
            Tumblers(
              typed: _typed.length,
              length: vault.lockState?.pinLength ?? 6,
              refused: _refused,
            ),
            const SizedBox(height: 14),
            prompt,
            const SizedBox(height: 18),
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxHeight: 296,
                  maxWidth: 400,
                ),
                child: Keypad(
                  onDigit: _digit,
                  onErase: _erase,
                  onBiometrics: _hasBiometrics ? _biometrics : null,
                  order: _order,
                  enabled: ready,
                ),
              ),
            ),
            forgot,
          ]
        : <Widget>[
            prompt,
            const SizedBox(height: 16),
            SecretField(
              label: 'Passphrase',
              controller: _passphrase,
              onSubmitted: ready ? _submit : null,
            ),
            const SizedBox(height: 12),
            WorkButton(
              label: 'Unlock',
              busy: vault.working,
              onPressed: ready ? () => _submit(_passphrase.text) : null,
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                forgot,
                if (_hasBiometrics)
                  IconButton(
                    tooltip: 'Unlock with fingerprint or face',
                    icon: const Icon(Icons.fingerprint_sharp, size: 30),
                    onPressed: _biometrics,
                  ),
              ],
            ),
          ];

    final fading = FadeTransition(
      opacity: widget.opening.drive(
        Tween(
          begin: 1.0,
          end: 0.0,
        ).chain(CurveTween(curve: const Interval(0, 0.22))),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.end,
        children: controls,
      ),
    );

    return SafeArea(
      minimum: const EdgeInsets.fromLTRB(kGutter, 8, kGutter, 8),
      child: LayoutBuilder(
        builder: (context, box) {
          final wide = box.maxWidth > box.maxHeight * 1.1;
          if (wide) {
            return Row(
              children: [
                Expanded(child: door),
                const SizedBox(width: kGutter),
                Expanded(child: Center(child: fading)),
              ],
            );
          }
          return Column(
            children: [
              if (warnings.isNotEmpty) _HazardLine(warnings),
              Expanded(child: door),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: box.maxHeight * 0.72,
                  maxWidth: 440,
                ),
                child: fading,
              ),
            ],
          );
        },
      ),
    );
  }
}

class _HazardLine extends StatelessWidget {
  const _HazardLine(this.hazards);
  final Set<Hazard> hazards;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Text(
      hazardText(hazards),
      textAlign: TextAlign.center,
      style: Face.small.copyWith(color: context.palette.stop),
    ),
  );
}

String hazardText(Set<Hazard> hazards) => [
  if (hazards.contains(Hazard.rooted))
    'This phone is rooted, so other apps may be able to read this one.',
  if (hazards.contains(Hazard.hooked))
    'Something is modifying this app while it runs.',
  if (hazards.contains(Hazard.debugger)) 'A debugger is attached.',
  if (hazards.contains(Hazard.emulator)) 'This is an emulator.',
].join(' ');
