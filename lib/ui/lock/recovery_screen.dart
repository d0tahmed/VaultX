import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../crypto/crypto_errors.dart';
import '../../state/vault_controller.dart';
import '../messages.dart';
import '../setup/choose_secret.dart';
import '../theme.dart';
import '../widgets/controls.dart';
import 'lock_screen.dart';

/// Puts a dash after every fourth character as a recovery key is typed.
class RecoveryKeyFormatter extends TextInputFormatter {
  const RecoveryKeyFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue old,
    TextEditingValue now,
  ) {
    final plain = now.text.toUpperCase().replaceAll(RegExp('[^0-9A-Z]'), '');
    final kept = plain.length > 28 ? plain.substring(0, 28) : plain;
    final text = [
      for (var i = 0; i < kept.length; i += 4)
        kept.substring(i, i + 4 > kept.length ? kept.length : i + 4),
    ].join('-');
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}

class RecoveryScreen extends StatefulWidget {
  const RecoveryScreen({super.key, this.lastResort = false});

  /// The PIN has stopped working, so there is no going back to it.
  final bool lastResort;

  @override
  State<RecoveryScreen> createState() => _RecoveryScreenState();
}

class _RecoveryScreenState extends State<RecoveryScreen> {
  final _key = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await context.read<VaultController>().recover(_key.text);
    } on AuthenticationFailure {
      _error = 'That key belongs to a different vault.';
    } on Exception catch (e) {
      _error = explain(e);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _erase() async {
    final vault = context.read<VaultController>();
    final sure = await askToConfirm(
      context,
      title: 'Erase this vault?',
      text:
          'Every password, photo and video in it is destroyed. '
          'Nobody can bring them back.',
      confirm: 'Erase',
      destructive: true,
    );
    if (sure) await vault.eraseEverything();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(automaticallyImplyLeading: !widget.lastResort),
    body: SafeArea(
      child: ReadingColumn(
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: kGutter),
          children: [
            Text('Recovery key', style: Face.title),
            const SizedBox(height: 12),
            Text(
              widget.lastResort
                  ? 'The PIN no longer opens this vault: every try has been '
                        'used up, or the phone lost the keys that checked it. '
                        'Your recovery key still works.'
                  : 'Type the 28 characters you wrote down when you made this '
                        'vault. You choose a new PIN right after.',
              style: Face.body,
            ),
            const SizedBox(height: 24),
            LabelledField(
              label: 'Recovery key',
              controller: _key,
              hint: 'XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX',
              error: _error,
              formatters: const [RecoveryKeyFormatter()],
              style: Face.mono,
              lines: 2,
              autofocus: !widget.lastResort,
              private: true,
              keyboardType: TextInputType.visiblePassword,
              onChanged: (_) => setState(() => _error = null),
            ),
            const SizedBox(height: 16),
            WorkButton(
              label: 'Open vault',
              busy: _busy,
              onPressed: _key.text.length == 34 ? _open : null,
            ),
            if (widget.lastResort) ...[
              const SizedBox(height: 32),
              Text(
                'Without the key, the only way on is to erase the vault and '
                'start again.',
                style: Face.small.copyWith(color: context.palette.inkSoft),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: _busy ? null : _erase,
                  style: ButtonStyle(
                    foregroundColor: WidgetStatePropertyAll(
                      context.palette.stop,
                    ),
                    padding: const WidgetStatePropertyAll(EdgeInsets.zero),
                  ),
                  child: const Text('Erase vault'),
                ),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

/// After recovery: a new PIN, because the old one is lost or used up.
class NewSecretScreen extends StatelessWidget {
  const NewSecretScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: ChooseSecret(
        title: 'Choose a new PIN',
        text: 'Your vault is open again. The old PIN stops working now.',
        action: 'Save',
        onChosen: context.read<VaultController>().finishRecovery,
      ),
    ),
  );
}

/// The PIN of a vault made by VaultX 3, before it is moved.
class LegacyScreen extends StatefulWidget {
  const LegacyScreen({super.key});

  @override
  State<LegacyScreen> createState() => _LegacyScreenState();
}

class _LegacyScreenState extends State<LegacyScreen> {
  final _pin = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await context.read<VaultController>().openLegacy(_pin.text);
    } on Exception catch (e) {
      _error = e is AuthenticationFailure ? e.message : explain(e);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: ReadingColumn(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(kGutter, 40, kGutter, 24),
          children: [
            Text('Move to the new vault', style: Face.title),
            const SizedBox(height: 12),
            Text(
              'VaultX 4 uses a new kind of vault. Enter the PIN you use today, '
              'and everything is copied over. Photos and videos, which version 3 '
              'did not encrypt, are encrypted on the way.',
              style: Face.body,
            ),
            const SizedBox(height: 24),
            SecretField(
              label: 'Current PIN',
              controller: _pin,
              error: _error,
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: (_) => _open(),
            ),
            const SizedBox(height: 16),
            WorkButton(
              label: 'Continue',
              busy: _busy,
              onPressed: _pin.text.isEmpty ? null : _open,
            ),
          ],
        ),
      ),
    ),
  );
}

class RefusedScreen extends StatelessWidget {
  const RefusedScreen({super.key});

  @override
  Widget build(BuildContext context) => _Stop(
    title: 'Vault kept shut',
    text:
        '${hazardText(context.read<VaultController>().hazards)} You asked '
        'VaultX not to open on a phone like this. Fix that and start the app '
        'again.',
  );
}

class BrokenScreen extends StatelessWidget {
  const BrokenScreen({super.key});

  @override
  Widget build(BuildContext context) => const _Stop(
    title: 'The vault cannot be read',
    text:
        'Its files are damaged. Restart the phone and open VaultX again. If '
        'this stays, clear the app\'s storage in Android settings, set up a '
        'new vault and restore your latest backup.',
  );
}

class _Stop extends StatelessWidget {
  const _Stop({required this.title, required this.text});
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: ReadingColumn(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(kGutter, 72, kGutter, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Face.title),
            const SizedBox(height: 12),
            Text(text, style: Face.body),
          ],
        ),
      ),
    ),
  );
}
