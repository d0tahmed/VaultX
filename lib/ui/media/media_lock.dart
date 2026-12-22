import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../crypto/crypto_errors.dart';
import '../../state/vault_controller.dart';
import '../lock/keypad.dart';
import '../lock/recovery_screen.dart';
import '../messages.dart';
import '../theme.dart';
import '../widgets/controls.dart';

/// Stands in for the media grid while its own PIN has not been entered.
class MediaLockScreen extends StatefulWidget {
  const MediaLockScreen({super.key});

  @override
  State<MediaLockScreen> createState() => _MediaLockScreenState();
}

class _MediaLockScreenState extends State<MediaLockScreen> {
  String _typed = '';
  String? _message;
  int _refused = 0;
  bool _busy = false;

  Future<void> _digit(int digit) async {
    final vault = context.read<VaultController>();
    final length = vault.mediaPinLength;
    if (_typed.length >= length) return;
    setState(() {
      _typed += '$digit';
      _message = null;
    });
    if (_typed.length < length) return;
    setState(() => _busy = true);
    try {
      await vault.openMedia(_typed);
      return;
    } on Exception catch (e) {
      _message = explain(e);
      _refused++;
    }
    if (mounted) {
      setState(() {
        _typed = '';
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final vault = context.watch<VaultController>();
    final spent = vault.mediaAttemptsLeft == 0;
    return TwoPart(
      padding: const EdgeInsets.only(bottom: 8),
      first: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const ScreenTitle('Media'),
          Padding(
            padding: const EdgeInsets.fromLTRB(kGutter, 0, kGutter, 20),
            child: Text(
              spent
                  ? 'The media PIN has stopped working after too many wrong '
                        'tries. Your recovery key opens photos and videos.'
                  : 'Photos and videos have a PIN of their own.',
              style: Face.body,
            ),
          ),
        ],
      ),
      second: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!spent) ...[
            Tumblers(
              typed: _typed.length,
              length: vault.mediaPinLength,
              refused: _refused,
            ),
            const SizedBox(height: 14),
            Text(
              _message ?? 'Enter the media PIN',
              textAlign: TextAlign.center,
              style: Face.strong.copyWith(
                color: _message == null ? null : context.palette.stop,
              ),
            ),
            const SizedBox(height: 18),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: kGutter),
              child: Center(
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
            ),
          ],
          TextButton(
            onPressed: () => askForRecoveryKey(
              context,
              title: 'Open with recovery key',
              text: 'Afterwards you can set a new media PIN in Settings.',
              action: 'Open',
              use: (key) async => vault.openMediaWithRecovery(key),
            ),
            child: const Text('Use recovery key'),
          ),
        ],
      ),
    );
  }
}

/// Asks for the recovery key and hands it to [use]. True once that worked.
Future<bool> askForRecoveryKey(
  BuildContext context, {
  required String title,
  required String text,
  required String action,
  required Future<void> Function(String key) use,
}) async =>
    await showPlate<bool>(
      context,
      title: title,
      builder: (_) => _KeyForm(text: text, action: action, use: use),
    ) ??
    false;

class _KeyForm extends StatefulWidget {
  const _KeyForm({required this.text, required this.action, required this.use});
  final String text;
  final String action;
  final Future<void> Function(String key) use;

  @override
  State<_KeyForm> createState() => _KeyFormState();
}

class _KeyFormState extends State<_KeyForm> {
  final _key = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _use() async {
    setState(() => _busy = true);
    try {
      await widget.use(_key.text);
      if (mounted) Navigator.pop(context, true);
      return;
    } on AuthenticationFailure {
      _error = 'That key belongs to a different vault.';
    } on Exception catch (e) {
      _error = explain(e);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(kGutter, 4, kGutter, 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(widget.text, style: Face.body),
        const SizedBox(height: 16),
        LabelledField(
          label: 'Recovery key',
          controller: _key,
          formatters: const [RecoveryKeyFormatter()],
          style: Face.mono,
          lines: 2,
          autofocus: true,
          private: true,
          error: _error,
          keyboardType: TextInputType.visiblePassword,
          onChanged: (_) => setState(() => _error = null),
        ),
        const SizedBox(height: 16),
        WorkButton(
          label: widget.action,
          busy: _busy,
          onPressed: _key.text.length == 34 ? _use : null,
        ),
      ],
    ),
  );
}
