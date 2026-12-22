import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../crypto/attempt_gate.dart';
import '../../crypto/pin_lock.dart';
import '../../platform/device.dart';
import '../../services/preferences.dart';
import '../../state/vault_controller.dart';
import '../../version.dart';
import '../lock/lock_screen.dart' show hazardText;
import '../media/media_lock.dart';
import '../messages.dart';
import '../setup/choose_secret.dart';
import '../setup/setup_flow.dart' show askForPassphrase;
import '../theme.dart';
import '../widgets/confirm_secret.dart';
import '../widgets/controls.dart';
import 'backup_screen.dart';
import 'new_recovery_screen.dart';

const String _sourceUrl = 'https://github.com/d0tahmed/VaultX';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final vault = context.watch<VaultController>();
    final prefs = vault.preferences;
    final p = context.palette;
    final usesPin = vault.lockState?.kind != SecretKind.passphrase;
    final secret = usesPin ? 'PIN' : 'passphrase';
    final last = vault.document.lastBackup;
    final actions = _Actions(context, vault);

    return ReadingColumn(
      child: ListView(
        padding: const EdgeInsets.only(bottom: 40),
        children: [
          const ScreenTitle('Settings'),
          PlateGroup(
            children: [
              PlateRow(title: 'Change $secret', onTap: actions.changeSecret),
              SwitchRow(
                title: 'Fingerprint or face',
                detail: vault.biometricsReady
                    ? 'Your $secret is still needed once a week.'
                    : 'Set up a fingerprint or face in Android first.',
                value: vault.lockState?.biometrics != null,
                onChanged: vault.biometricsReady ? actions.biometrics : null,
              ),
              if (usesPin)
                SwitchRow(
                  title: 'Shuffle the keypad',
                  detail:
                      'Digits change places, so smudges and onlookers give '
                      'nothing away.',
                  value: prefs.shuffleKeypad,
                  onChanged: (on) =>
                      vault.prefer((p) => p.setShuffleKeypad(on)),
                ),
              PlateRow(
                title: 'Lock after leaving the app',
                detail:
                    '${_delay(vault.document.lockAfterSeconds)}. Turning the '
                    'screen off always locks at once.',
                onTap: actions.lockDelay,
              ),
            ],
          ),
          const SectionLabel('Wrong tries'),
          PlateGroup(
            children: [
              SwitchRow(
                title: 'Erase after 8 wrong tries',
                detail: prefs.eraseWhenExhausted
                    ? 'The eighth destroys everything in the vault.'
                    : 'The eighth turns the $secret off for good. Only the '
                          'recovery key opens the vault then.',
                value: prefs.eraseWhenExhausted,
                onChanged: (on) =>
                    vault.prefer((p) => p.setEraseWhenExhausted(on)),
              ),
              SwitchRow(
                title: 'Take a photo from the third on',
                detail: 'With the front camera, encrypted into the access log.',
                value: prefs.photographIntruders,
                onChanged: actions.photograph,
              ),
            ],
          ),
          const SectionLabel('Backup and recovery'),
          PlateGroup(
            children: [
              PlateRow(
                title: 'Back up passwords',
                detail: last == null
                    ? 'Never. If this phone is lost, so are they.'
                    : 'Last one ${day(last)}. Photos and videos are not '
                          'included.',
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const BackupScreen()),
                ),
              ),
              PlateRow(title: 'Restore a backup', onTap: actions.restore),
              PlateRow(
                title: 'Make a new recovery key',
                detail: 'The one on paper stops working.',
                onTap: actions.newRecovery,
              ),
            ],
          ),
          const SectionLabel('Photos and videos'),
          PlateGroup(
            children: [
              if (!vault.mediaHasPin)
                PlateRow(
                  title: 'Give them their own PIN',
                  detail:
                      'Then nobody who borrows your open vault can look at '
                      'them.',
                  onTap: actions.setMediaPin,
                )
              else ...[
                PlateRow(title: 'Change media PIN', onTap: actions.setMediaPin),
                PlateRow(
                  title: 'Remove media PIN',
                  onTap: actions.removeMediaPin,
                ),
              ],
            ],
          ),
          const SectionLabel('This phone'),
          PlateGroup(
            children: [
              PlateRow(
                title: switch (vault.gateStrength) {
                  GateStrength.hardware =>
                    'PIN limit held by the security chip',
                  GateStrength.system => 'PIN limit held by Android',
                  GateStrength.app => 'PIN limit held by VaultX',
                },
                detail: switch (vault.gateStrength) {
                  GateStrength.hardware =>
                    'Each try uses up a key inside the chip. Changing the app '
                        'or rooting the phone gives no extra tries.',
                  GateStrength.system =>
                    'Each try uses up a key in Android\'s keystore. Changing '
                        'the app gives no extra tries. Root access might.',
                  GateStrength.app =>
                    'This Android version cannot make single-use keys. The '
                        'keys still never leave the phone, but a rooted phone '
                        'could allow extra tries. A passphrase is safer here.',
                },
              ),
              if (vault.hazards.isNotEmpty)
                PlateRow(
                  title: 'Something is off',
                  detail: hazardText(vault.hazards),
                  color: p.stop,
                ),
              SwitchRow(
                title: 'Refuse to open on a rooted phone',
                detail:
                    'Also when the app is being debugged or modified. These '
                    'checks can be fooled, so they are a tripwire and not a '
                    'wall.',
                value: prefs.refuseHazards,
                onChanged: actions.refuseHazards,
              ),
            ],
          ),
          const SectionLabel('Look'),
          PlateGroup(
            children: [
              PlateRow(
                title: 'Appearance',
                detail: _appearance(prefs.appearance),
                onTap: actions.appearance,
              ),
              SwitchRow(
                title: '3D lock',
                detail: 'Off shows a still picture and saves some battery.',
                value: prefs.liveDial,
                onChanged: (on) => vault.prefer((p) => p.setLiveDial(on)),
              ),
            ],
          ),
          const SectionLabel('About'),
          PlateGroup(
            children: [
              PlateRow(
                title: 'VaultX $appVersion',
                detail: 'Free and open source, MIT licence',
                trailing: Icon(Icons.open_in_new_sharp, color: p.inkSoft),
                onTap: () => vault.device.openUrl(_sourceUrl),
              ),
              PlateRow(
                title: 'Licences',
                onTap: () => showLicensePage(
                  context: context,
                  applicationName: 'VaultX',
                  applicationVersion: appVersion,
                ),
              ),
            ],
          ),
          const SizedBox(height: 28),
          PlateGroup(
            children: [
              PlateRow(
                title: 'Erase vault',
                color: p.stop,
                onTap: actions.erase,
              ),
            ],
          ),
        ],
      ),
    );
  }

  static String _delay(int seconds) => switch (seconds) {
    0 => 'At once',
    < 60 => 'After $seconds seconds',
    60 => 'After a minute',
    _ => 'After ${seconds ~/ 60} minutes',
  };

  static String _appearance(Appearance value) => switch (value) {
    Appearance.system => 'Same as the phone',
    Appearance.light => 'Light',
    Appearance.dark => 'Dark',
  };
}

/// What the rows do. Kept apart so the list above reads as a list.
final class _Actions {
  const _Actions(this.context, this.vault);
  final BuildContext context;
  final VaultController vault;

  Future<void> _try(Future<void> Function() work) async {
    try {
      await work();
    } on BiometricCancelled {
      return;
    } on Exception catch (e) {
      if (context.mounted) showNotice(context, explain(e));
    }
  }

  Future<void> changeSecret() async {
    final sure = await confirmSecret(
      context,
      why: 'Enter the current one first.',
    );
    if (!sure || !context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => Scaffold(
          appBar: AppBar(),
          body: SafeArea(
            child: ChooseSecret(
              title: 'New PIN',
              text: 'The old one stops working at once.',
              action: 'Save',
              onChosen: (secret, kind) async {
                final navigator = Navigator.of(context);
                await vault.changeSecret(secret, kind);
                navigator.pop();
              },
            ),
          ),
        ),
      ),
    );
  }

  Future<void> biometrics(bool on) => _try(() async {
    if (!on) return vault.disableBiometrics();
    final sure = await confirmSecret(
      context,
      why:
          'Anyone whose fingerprint or face is set up on this phone will be '
          'able to open the vault.',
    );
    if (sure) await vault.enableBiometrics();
  });

  Future<T?> _choose<T>(String title, T current, List<(T, String)> options) =>
      showPlate<T>(
        context,
        title: title,
        builder: (context) => Column(
          children: [
            for (final (value, label) in options)
              Semantics(
                selected: value == current,
                child: PlateRow(
                  title: label,
                  trailing: value == current
                      ? const Icon(Icons.check_sharp)
                      : const SizedBox.square(dimension: 24),
                  onTap: () => Navigator.pop(context, value),
                ),
              ),
          ],
        ),
      );

  Future<void> lockDelay() => _try(() async {
    final seconds = await _choose(
      'Lock after leaving the app',
      vault.document.lockAfterSeconds,
      [
        for (final seconds in const [0, 30, 60, 300])
          (seconds, SettingsScreen._delay(seconds)),
      ],
    );
    if (seconds != null) await vault.setLockAfter(seconds);
  });

  Future<void> appearance() async {
    final value = await _choose('Appearance', vault.preferences.appearance, [
      for (final value in Appearance.values)
        (value, SettingsScreen._appearance(value)),
    ]);
    if (value != null) await vault.prefer((p) => p.setAppearance(value));
  }

  Future<void> photograph(bool on) => _try(() async {
    if (!await vault.setPhotographIntruders(on) && context.mounted) {
      showNotice(context, 'VaultX needs the camera permission for that.');
    }
  });

  Future<void> refuseHazards(bool on) async {
    if (on && vault.hazards.isNotEmpty) {
      final sure = await askToConfirm(
        context,
        title: 'This would lock you out',
        text:
            '${hazardText(vault.hazards)} With this on, the vault will not '
            'open on this phone until that changes.',
        confirm: 'Turn on anyway',
        destructive: true,
      );
      if (!sure) return;
    }
    await vault.prefer((p) => p.setRefuseHazards(on));
  }

  Future<void> restore() => _try(() async {
    final file = await vault.pickBackup();
    if (file == null || !context.mounted) return;
    var changed = 0;
    final done = await askForPassphrase(
      context,
      title: 'Restore a backup',
      action: 'Restore',
      use: (passphrase) async =>
          changed = await vault.importBackup(file, passphrase),
    );
    if (!done || !context.mounted) return;
    showNotice(
      context,
      changed == 0
          ? 'Nothing new in that backup'
          : 'Added or updated $changed ${changed == 1 ? 'login' : 'logins'}',
    );
  });

  Future<bool> _openMedia() async {
    if (vault.mediaOpen) return true;
    showNotice(context, 'Open Media with its PIN first.');
    return false;
  }

  Future<void> newRecovery() async {
    if (!await _openMedia() || !context.mounted) return;
    final sure = await confirmSecret(
      context,
      why: 'Whoever holds the recovery key can open the vault.',
    );
    if (!sure || !context.mounted) return;
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const NewRecoveryScreen()));
  }

  Future<void> setMediaPin() async {
    if (!await _openMedia() || !context.mounted) return;
    var key = '';
    final known = await askForRecoveryKey(
      context,
      title: 'Recovery key needed',
      text:
          'It will be able to open photos and videos if you forget their PIN, '
          'so VaultX has to see it once.',
      action: 'Continue',
      use: (typed) async {
        await vault.checkRecoveryKey(typed);
        key = typed;
      },
    );
    if (!known || !context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => Scaffold(
          appBar: AppBar(),
          body: SafeArea(
            child: ChooseSecret(
              title: 'Media PIN',
              text: 'Pick one that differs from the PIN of the vault.',
              action: 'Save',
              pinOnly: true,
              onChosen: (pin, _) async {
                final navigator = Navigator.of(context);
                await vault.setMediaPin(pin, key);
                navigator.pop();
              },
            ),
          ),
        ),
      ),
    );
  }

  Future<void> removeMediaPin() async {
    if (!await _openMedia() || !context.mounted) return;
    final sure = await askToConfirm(
      context,
      title: 'Remove the media PIN?',
      text: 'Photos and videos then open together with the vault.',
      confirm: 'Remove',
    );
    if (sure) await _try(vault.removeMediaPin);
  }

  Future<void> erase() async {
    final sure = await askToConfirm(
      context,
      title: 'Erase this vault?',
      text:
          'Every password, photo and video in it is destroyed, along with the '
          'keys. Nobody can bring them back.',
      confirm: 'Continue',
      destructive: true,
    );
    if (!sure || !context.mounted) return;
    if (await confirmSecret(context, why: 'This cannot be undone.')) {
      await vault.eraseEverything();
    }
  }
}
