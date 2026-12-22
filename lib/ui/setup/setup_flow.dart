import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../crypto/pin_lock.dart';
import '../../crypto/recovery_code.dart';
import '../../platform/device.dart';
import '../../services/legacy_vault.dart';
import '../../state/vault_controller.dart';
import '../lock/lock_door.dart';
import '../messages.dart';
import '../theme.dart';
import '../widgets/controls.dart';
import '../widgets/step_scale.dart';
import 'choose_secret.dart';
import 'recovery_key_card.dart';

enum _Step { welcome, secret, key, check, create, biometrics }

/// Makes a new vault: PIN, recovery key, then fingerprint if there is one.
class SetupFlow extends StatefulWidget {
  const SetupFlow({super.key});

  @override
  State<SetupFlow> createState() => _SetupFlowState();
}

class _SetupFlowState extends State<SetupFlow> {
  late final VaultController _vault = context.read();
  late _Step _step = _vault.isUpgrade ? _Step.secret : _Step.welcome;

  final RecoveryCode _code = RecoveryCode.generate();
  final int _group = math.Random.secure().nextInt(RecoveryCode.groupCount);
  String _secret = '';
  SecretKind _kind = SecretKind.pin;
  LegacyReport? _report;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  void _go(_Step step) => setState(() => _step = step);

  void _back() {
    if (_step.index < _Step.create.index && _step.index > 0) {
      _go(_Step.values[_step.index - 1]);
    }
  }

  Future<void> _create() async {
    setState(() {
      _step = _Step.create;
      _error = null;
    });
    try {
      _report = await _vault.createVault(
        secret: _secret,
        kind: _kind,
        recovery: _code,
      );
      _secret = '';
      if (!mounted) return;
      if (_vault.biometricsReady || _report != null) {
        _go(_Step.biometrics);
      } else {
        _vault.finishSetup();
      }
    } on Exception catch (e) {
      if (mounted) setState(() => _error = explain(e));
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _step == _Step.welcome,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _back();
    },
    child: SafeArea(
      child: Column(
        children: [
          if (_step != _Step.welcome)
            Padding(
              padding: const EdgeInsets.fromLTRB(kGutter, 12, kGutter, 0),
              child: StepScale(step: _step.index - 1, count: 5),
            ),
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              child: KeyedSubtree(key: ValueKey(_step), child: _body()),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _body() => switch (_step) {
    _Step.welcome => _Welcome(onStart: () => _go(_Step.secret)),
    _Step.secret => ChooseSecret(
      title: _vault.isUpgrade ? 'Choose a new PIN' : 'Choose a PIN',
      text: _vault.isUpgrade
          ? 'The old one was easy to crack from a copy of the files, so please '
                'pick a different one.'
          : 'It opens the vault on this phone and nowhere else.',
      action: 'Continue',
      onChosen: (secret, kind) async {
        _secret = secret;
        _kind = kind;
        _go(_Step.key);
      },
    ),
    _Step.key => _KeyStep(code: _code, onNext: () => _go(_Step.check)),
    _Step.check => _Page(
      title: 'Check your paper',
      text: 'Type group ${_group + 1} of the recovery key.',
      children: [
        RecoveryKeyCheck(code: _code, group: _group, onRight: _create),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: _back,
            child: const Text('Show the key again'),
          ),
        ),
      ],
    ),
    _Step.create =>
      _error == null
          ? _Page(
              title: _vault.isUpgrade
                  ? 'Moving everything over'
                  : 'Building the vault',
              text: _vault.isUpgrade
                  ? 'Photos and videos are being encrypted. Keep the app open.'
                  : 'This takes a few seconds.',
              children: const [LinearProgressIndicator()],
            )
          : _Page(
              title: 'That did not work',
              text: _error!,
              children: [WorkButton(label: 'Try again', onPressed: _create)],
            ),
    _Step.biometrics => _LastStep(report: _report),
  };
}

class _Page extends StatelessWidget {
  const _Page({required this.title, this.text, required this.children});
  final String title;
  final String? text;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => ReadingColumn(
    child: ListView(
      padding: const EdgeInsets.fromLTRB(kGutter, 24, kGutter, 24),
      children: [
        Text(title, style: Face.title),
        if (text case final text?) ...[
          const SizedBox(height: 10),
          Text(text, style: Face.body),
        ],
        const SizedBox(height: 24),
        ...children,
      ],
    ),
  );
}

class _Welcome extends StatefulWidget {
  const _Welcome({required this.onStart});
  final VoidCallback onStart;

  @override
  State<_Welcome> createState() => _WelcomeState();
}

class _WelcomeState extends State<_Welcome> {
  final _driver = DoorDriver();
  String? _error;

  @override
  void dispose() {
    _driver.dispose();
    super.dispose();
  }

  Future<void> _restore() async {
    final vault = context.read<VaultController>();
    final file = await vault.pickBackup().onError<Exception>((e, _) {
      if (mounted) setState(() => _error = explain(e));
      return null;
    });
    if (file == null || !mounted) return;
    final opened = await askForPassphrase(
      context,
      title: 'Open backup',
      action: 'Open',
      use: (passphrase) => vault.openBackupForSetup(file, passphrase),
    );
    if (opened) widget.onStart();
  }

  @override
  Widget build(BuildContext context) {
    final vault = context.watch<VaultController>();
    return TwoPart(
      padding: const EdgeInsets.fromLTRB(kGutter, 8, kGutter, 12),
      fills: true,
      first: LockDoor(driver: _driver, live: vault.preferences.liveDial),
      second: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('VaultX', style: Face.title.copyWith(fontSize: 38)),
          const SizedBox(height: 8),
          Text(
            'Passwords, photos and videos, locked on this phone. '
            'There is no account and no server.',
            style: Face.body,
          ),
          if (_error ??
                  (vault.erasedItself
                      ? 'The last vault was erased after too many wrong '
                            'tries.'
                      : null)
              case final remark?) ...[
            const SizedBox(height: 16),
            Remark(remark, color: context.palette.stop),
          ],
          const SizedBox(height: 24),
          FilledButton(
            onPressed: () {
              _driver.press();
              widget.onStart();
            },
            child: const Text('Create a vault'),
          ),
          const SizedBox(height: 4),
          TextButton(
            onPressed: _restore,
            child: const Text('Restore a backup'),
          ),
        ],
      ),
    );
  }
}

class _KeyStep extends StatelessWidget {
  const _KeyStep({required this.code, required this.onNext});
  final RecoveryCode code;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    final vault = context.watch<VaultController>();
    final erases = vault.preferences.eraseWhenExhausted;
    return _Page(
      title: 'Your recovery key',
      text:
          'Write it on paper and keep it away from the phone. It opens the '
          'vault if you forget the PIN. It is shown only now.',
      children: [
        RecoveryKeyCard(code),
        const SizedBox(height: 20),
        PlateGroup(
          children: [
            SwitchRow(
              title: 'Erase after 8 wrong tries',
              detail: erases
                  ? 'The eighth wrong PIN destroys everything. The recovery '
                        'key cannot undo that.'
                  : 'The eighth wrong PIN turns the PIN off for good. Only the '
                        'recovery key opens the vault then.',
              value: erases,
              onChanged: (value) =>
                  vault.prefer((p) => p.setEraseWhenExhausted(value)),
            ),
          ],
        ),
        const SizedBox(height: 24),
        FilledButton(onPressed: onNext, child: const Text('I wrote it down')),
      ],
    );
  }
}

class _LastStep extends StatefulWidget {
  const _LastStep({required this.report});
  final LegacyReport? report;

  @override
  State<_LastStep> createState() => _LastStepState();
}

class _LastStepState extends State<_LastStep> {
  bool _busy = false;
  String? _error;

  Future<void> _enable() async {
    final vault = context.read<VaultController>();
    setState(() => _busy = true);
    try {
      await vault.enableBiometrics();
      vault.finishSetup();
    } on BiometricCancelled {
      _error = null;
    } on Exception catch (e) {
      _error = explain(e);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final vault = context.read<VaultController>();
    final report = widget.report;
    final moved = report == null
        ? null
        : 'Moved ${report.entries} passwords and ${report.media} photos and '
              'videos.${report.mediaMissing > 0 ? ' ${report.mediaMissing} '
                        'files were already missing from the old vault.' : ''}';
    if (!vault.biometricsReady) {
      return _Page(
        title: 'All moved',
        text: moved,
        children: [
          FilledButton(
            onPressed: vault.finishSetup,
            child: const Text('Open the vault'),
          ),
        ],
      );
    }
    return _Page(
      title: 'Unlock with a touch?',
      text:
          '${moved == null ? '' : '$moved\n\n'}Your fingerprint or face can '
          'open the vault too. Android holds the key for it and destroys that '
          'key if anyone adds a new fingerprint or face to this phone.',
      children: [
        if (_error case final error?) ...[
          Remark(error, color: context.palette.stop),
          const SizedBox(height: 16),
        ],
        WorkButton(label: 'Turn it on', busy: _busy, onPressed: _enable),
        const SizedBox(height: 4),
        TextButton(
          onPressed: _busy ? null : vault.finishSetup,
          child: const Text('Not now'),
        ),
      ],
    );
  }
}

/// Asks for a backup's passphrase and hands it to [use], staying open while
/// it is wrong. True once [use] succeeded.
Future<bool> askForPassphrase(
  BuildContext context, {
  required String title,
  required String action,
  required Future<void> Function(String passphrase) use,
}) async =>
    await showPlate<bool>(
      context,
      title: title,
      builder: (_) => _PassphraseForm(action: action, use: use),
    ) ??
    false;

class _PassphraseForm extends StatefulWidget {
  const _PassphraseForm({required this.action, required this.use});
  final String action;
  final Future<void> Function(String) use;

  @override
  State<_PassphraseForm> createState() => _PassphraseFormState();
}

class _PassphraseFormState extends State<_PassphraseForm> {
  final _phrase = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _phrase.dispose();
    super.dispose();
  }

  Future<void> _use() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.use(_phrase.text);
      if (mounted) Navigator.pop(context, true);
      return;
    } on Exception catch (e) {
      _error = explainBackup(e);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(kGutter, 8, kGutter, 8),
    child: Column(
      children: [
        SecretField(
          label: 'Backup passphrase',
          controller: _phrase,
          autofocus: true,
          error: _error,
          onChanged: (_) => setState(() => _error = null),
          onSubmitted: (_) => _use(),
        ),
        const SizedBox(height: 16),
        WorkButton(
          label: widget.action,
          busy: _busy,
          onPressed: _phrase.text.isEmpty ? null : _use,
        ),
      ],
    ),
  );
}
