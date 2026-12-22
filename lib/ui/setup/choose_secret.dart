import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../crypto/pin_lock.dart';
import '../../services/password_strength.dart';
import '../../services/pin_rules.dart';
import '../lock/keypad.dart';
import '../messages.dart';
import '../theme.dart';
import '../widgets/controls.dart';
import '../widgets/ruler.dart';

/// Asks for a new PIN or passphrase, twice.
class ChooseSecret extends StatefulWidget {
  const ChooseSecret({
    super.key,
    required this.title,
    required this.text,
    required this.action,
    required this.onChosen,
    this.pinOnly = false,
  });

  final String title;
  final String text;

  /// Label of the last button.
  final String action;
  final bool pinOnly;
  final Future<void> Function(String secret, SecretKind kind) onChosen;

  @override
  State<ChooseSecret> createState() => _ChooseSecretState();
}

class _ChooseSecretState extends State<ChooseSecret> {
  /// A passphrase has no key-by-key limit, so it must stand on its own.
  static const double _minimumStrength = 9;

  final _phrase = TextEditingController();
  SecretKind _kind = SecretKind.pin;
  String _typed = '';
  String? _first;
  String? _problem;
  int _refused = 0;
  bool _busy = false;

  @override
  void dispose() {
    _phrase.dispose();
    super.dispose();
  }

  bool get _pin => _kind == SecretKind.pin;
  String get _current => _pin ? _typed : _phrase.text;

  bool get _enough => _pin
      ? _typed.length >= PinRules.minLength
      : _first != null
      ? _phrase.text.isNotEmpty
      : PasswordStrength.estimate(_phrase.text) >= _minimumStrength;

  void _clear() {
    _typed = '';
    _phrase.clear();
  }

  void _digit(int digit) {
    if (_typed.length >= PinRules.maxLength) return;
    setState(() {
      _typed += '$digit';
      _problem = null;
    });
    // The second time the length is known, so no button is needed.
    if (_first != null && _typed.length == _first!.length) _next();
  }

  Future<void> _next() async {
    final secret = _current, first = _first;
    if (first == null) {
      final problem = _pin ? PinRules.problemWith(secret) : null;
      setState(() {
        _problem = problem;
        if (problem == null) _first = secret;
        if (problem != null) _refused++;
        _clear();
      });
      return;
    }
    if (secret != first) {
      setState(() {
        _problem = 'Those did not match. Start over.';
        _refused++;
        _first = null;
        _clear();
      });
      return;
    }
    setState(() => _busy = true);
    try {
      await widget.onChosen(secret, _kind);
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _problem = explain(e);
        _first = null;
        _clear();
      });
    }
    if (mounted) setState(() => _busy = false);
  }

  void _switchKind() => setState(() {
    _kind = _pin ? SecretKind.passphrase : SecretKind.pin;
    _first = null;
    _problem = null;
    _clear();
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final again = _first != null;
    final header = [
      Text(
        again ? (_pin ? 'Enter it again' : 'Type it again') : widget.title,
        style: Face.title,
      ),
      const SizedBox(height: 10),
      Text(
        again
            ? 'Once more, so that a slip cannot lock you out.'
            : _pin
            ? widget.text
            : 'Four or more unrelated words are easy to remember and very hard '
                  'to guess.',
        style: Face.body,
      ),
    ];
    final problem = Semantics(
      liveRegion: true,
      child: Text(
        _problem ?? (_pin && !again ? '6 to 12 digits' : ''),
        textAlign: TextAlign.center,
        style: Face.label.copyWith(
          color: _problem == null ? p.inkSoft : p.stop,
        ),
      ),
    );
    final button = WorkButton(
      label: again ? widget.action : 'Continue',
      busy: _busy,
      onPressed: _enough ? _next : null,
    );
    final other = widget.pinOnly
        ? const SizedBox(height: 8)
        : TextButton(
            onPressed: _busy ? null : _switchKind,
            child: Text(
              _pin ? 'Use a passphrase instead' : 'Use a PIN instead',
            ),
          );

    if (!_pin) {
      return ReadingColumn(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(kGutter, 24, kGutter, 24),
          children: [
            ...header,
            const SizedBox(height: 24),
            SecretField(
              key: ValueKey(again),
              label: again ? 'Passphrase again' : 'Passphrase',
              controller: _phrase,
              autofocus: true,
              onChanged: (_) => setState(() => _problem = null),
              onSubmitted: (_) => _enough ? _next() : null,
            ),
            const SizedBox(height: 16),
            if (!again && _phrase.text.isNotEmpty) ...[
              StrengthScale(magnitude: PasswordStrength.estimate(_phrase.text)),
              const SizedBox(height: 16),
            ],
            if (_problem != null) ...[problem, const SizedBox(height: 16)],
            button,
            Center(child: other),
          ],
        ),
      );
    }
    return TwoPart(
      first: Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: header,
        ),
      ),
      second: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Tumblers(
            typed: _typed.length,
            length:
                _first?.length ?? math.max(PinRules.minLength, _typed.length),
            refused: _refused,
          ),
          const SizedBox(height: 12),
          problem,
          const SizedBox(height: 14),
          Center(
            child: SizedBox(
              width: 400,
              height: Keypad.heightOn(context),
              child: Keypad(
                enabled: !_busy,
                onDigit: _digit,
                onErase: () => setState(() {
                  if (_typed.isNotEmpty) {
                    _typed = _typed.substring(0, _typed.length - 1);
                  }
                }),
              ),
            ),
          ),
          const SizedBox(height: 14),
          button,
          Center(child: other),
        ],
      ),
    );
  }
}
