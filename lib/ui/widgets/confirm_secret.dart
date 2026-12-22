import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../crypto/pin_lock.dart';
import '../../state/vault_controller.dart';
import '../messages.dart';
import '../theme.dart';
import 'controls.dart';

/// Asks for the PIN again before something that could give the vault away.
/// True once it was right.
Future<bool> confirmSecret(BuildContext context, {required String why}) async =>
    await showPlate<bool>(
      context,
      title: 'Enter your PIN',
      builder: (_) => _ConfirmForm(why: why),
    ) ??
    false;

class _ConfirmForm extends StatefulWidget {
  const _ConfirmForm({required this.why});
  final String why;

  @override
  State<_ConfirmForm> createState() => _ConfirmFormState();
}

class _ConfirmFormState extends State<_ConfirmForm> {
  final _secret = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _secret.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    final vault = context.read<VaultController>();
    final result = await vault.confirm(_secret.text);
    if (!mounted) return;
    if (result == UnlockResult.opened) return Navigator.pop(context, true);
    _secret.clear();
    setState(
      () => _error = switch (result) {
        UnlockResult.wrong =>
          'Wrong. ${tries(vault.lockState?.attemptsLeft ?? 0)} left.',
        UnlockResult.waiting =>
          'Wait ${clock(vault.waitLeft)} before the next try.',
        UnlockResult.failed =>
          'Something went wrong. '
              '${tries(vault.lockState?.attemptsLeft ?? 0)} left.',
        _ => 'The phone\'s keystore did not answer. Try again.',
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final vault = context.watch<VaultController>();
    final pin = vault.lockState?.kind != SecretKind.passphrase;
    return Padding(
      padding: const EdgeInsets.fromLTRB(kGutter, 4, kGutter, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.why, style: Face.body),
          const SizedBox(height: 16),
          LabelledField(
            label: pin ? 'PIN' : 'Passphrase',
            controller: _secret,
            autofocus: true,
            obscure: true,
            private: true,
            error: _error,
            action: TextInputAction.done,
            keyboardType: pin
                ? TextInputType.number
                : TextInputType.visiblePassword,
            onChanged: (_) => setState(() => _error = null),
            onSubmitted: (_) => _check(),
          ),
          const SizedBox(height: 16),
          WorkButton(
            label: 'Continue',
            busy: vault.working,
            onPressed: _secret.text.isEmpty ? null : _check,
          ),
        ],
      ),
    );
  }
}
