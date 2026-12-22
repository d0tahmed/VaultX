import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaultx/platform/device.dart';
import 'package:vaultx/services/access_log.dart';
import 'package:vaultx/state/vault_controller.dart';
import 'package:vaultx/ui/home/shell.dart';
import 'package:vaultx/ui/lock/keypad.dart';

import '_support.dart';

void main() {
  phoneTest('the right PIN opens the vault and a wrong one does not', (
    tester,
    rig,
  ) async {
    expect(find.byType(Shell), findsNothing);

    await rig.type('111112');
    expect(find.text('Wrong PIN. 7 tries left.'), findsOneWidget);
    expect(find.byType(Shell), findsNothing);

    await rig.type(testPin);
    await rig.settle();
    expect(rig.vault.phase, Phase.open);
    expect(find.byType(Shell), findsOneWidget);
    expect(find.byType(Keypad), findsNothing);
    // Getting in restores all eight tries.
    expect(rig.vault.lockState!.attemptsLeft, 8);
    // "8 wrong tries" is written out in setup and settings.
    expect(rig.vault.service.attempts, 8);
  });

  phoneTest('digits typed while a PIN is being checked are not queued', (
    tester,
    rig,
  ) async {
    for (final digit in '111112111113'.split('')) {
      await tester.tap(find.bySemanticsLabel(digit).last, warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 5));
    }
    await rig.settle();
    expect(rig.vault.lockState!.attemptsLeft, 7);
  });

  phoneTest('waiting is enforced by the lock screen and by the service', (
    tester,
    rig,
  ) async {
    for (var i = 0; i < 4; i++) {
      await rig.type('11111${i + 2}');
    }
    expect(rig.vault.waitLeft, greaterThan(const Duration(seconds: 20)));
    expect(find.textContaining('Next try in'), findsOneWidget);
    await rig.type(testPin);
    expect(rig.vault.phase, Phase.locked);
    final result = await tester.runAsync(() => rig.vault.unlock(testPin));
    expect(result, UnlockResult.waiting);
    expect(rig.vault.lockState!.attemptsLeft, 4);
  });

  phoneTest('the eighth wrong PIN erases the vault', (tester, rig) async {
    for (var i = 0; i < 8; i++) {
      rig.phone.elapsedMs += 3600000;
      await tester.runAsync(() => rig.vault.unlock('11111${i + 1}'));
    }
    await rig.settle();
    expect(rig.vault.phase, Phase.setup);
    expect(find.textContaining('was erased'), findsOneWidget);
    expect(rig.phone.gate.answered, greaterThanOrEqualTo(8));
    expect(await rig.phone.gate.aliases(), isEmpty);
  });

  phoneTest('without erasing, only the recovery key opens a dead lock', (
    tester,
    rig,
  ) async {
    await tester.runAsync(
      () => rig.vault.prefer((p) => p.setEraseWhenExhausted(false)),
    );
    for (var i = 0; i < 8; i++) {
      rig.phone.elapsedMs += 3600000;
      await tester.runAsync(() => rig.vault.unlock('11111${i + 1}'));
    }
    await rig.settle();
    expect(rig.vault.phase, Phase.recovery);

    await tester.enterText(
      find.byType(TextField),
      rig.recovery.formatted.toLowerCase(),
    );
    await rig.settle();
    await rig.tapText('Open vault');
    await rig.until(find.text('Choose a new PIN'));
    await rig.type('739164');
    await rig.tapText('Continue');
    await rig.type('739164');
    await rig.until(find.byType(Shell));
    expect(rig.vault.phase, Phase.open);
    final records = await tester.runAsync(rig.vault.accessRecords);
    expect(
      records!.map((record) => record.kind),
      contains(AccessKind.openedWithRecovery),
    );
  });

  phoneTest('locking takes open dialogs and pages with it', (
    tester,
    rig,
  ) async {
    await rig.type(testPin);
    await rig.addLogin('Bookshop', password: 'visible-secret');
    await rig.settle();
    await rig.tapText('Bookshop');
    await tester.tap(find.byTooltip('Show password'));
    await rig.settle();
    expect(find.text('visible-secret'), findsOneWidget);
    await tester.tap(find.byTooltip('Delete'));
    await rig.settle();
    expect(find.byType(AlertDialog), findsOneWidget);

    rig.phone.onScreenOff!();
    await tester.pump();
    expect(find.text('visible-secret'), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(Shell), findsNothing);
    expect(rig.vault.phase, Phase.locked);
  });

  group('leaving the app', () {
    Future<void> leave(WidgetTester tester) async {
      for (final state in const [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump(const Duration(milliseconds: 20));
    }

    Future<void> comeBack(WidgetTester tester) async {
      for (final state in const [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
    }

    phoneTest('for a moment keeps the vault open', (tester, rig) async {
      await rig.type(testPin);
      await leave(tester);
      expect(rig.vault.veiled, isTrue);
      rig.phone.elapsedMs += 5000;
      await comeBack(tester);
      await rig.settle();
      expect(rig.vault.phase, Phase.open);
      expect(rig.vault.veiled, isFalse);
    });

    phoneTest('for long locks it, even if timers slept too', (
      tester,
      rig,
    ) async {
      await rig.type(testPin);
      await leave(tester);
      // The phone slept: time since boot moved on, Dart's timers did not.
      rig.phone.elapsedMs += 45000;
      await comeBack(tester);
      await rig.settle();
      expect(rig.vault.phase, Phase.locked);
    });
  });

  phoneTest('an unfinished login survives the lock', (tester, rig) async {
    await rig.type(testPin);
    await rig.tapText('Add login');
    await tester.enterText(find.byType(TextField).first, 'Half a login');
    await rig.settle();
    rig.vault.lock();
    await rig.settle();
    expect(find.text('Half a login'), findsNothing);
    await rig.type(testPin);
    await rig.settle();
    expect(find.text('Half a login'), findsOneWidget);
    expect(find.text('New login'), findsOneWidget);
  });

  group('biometrics', () {
    void fingers(FakePhone phone) => phone.hasBiometrics = true;

    phoneTest(prepare: fingers, 'open the vault', (tester, rig) async {
      await rig.type(testPin);
      await tester.runAsync(rig.vault.enableBiometrics);
      rig.vault.lock();
      await rig.settle();
      await tester.tap(
        find.bySemanticsLabel('Unlock with fingerprint or face'),
      );
      await rig.settle();
      expect(rig.vault.phase, Phase.open);
    });

    phoneTest(prepare: fingers, 'are not enough after a week', (
      tester,
      rig,
    ) async {
      await rig.type(testPin);
      await tester.runAsync(rig.vault.enableBiometrics);
      rig.vault.document.lastPinUnlock = DateTime.now().subtract(
        const Duration(days: 8),
      );
      await tester.runAsync(() => rig.vault.setLockAfter(30));
      rig.vault.lock();
      final result = await tester.runAsync(rig.vault.unlockWithBiometrics);
      expect(result, UnlockResult.pinDue);
      expect(rig.vault.phase, Phase.locked);
      expect(() => rig.vault.document, throwsA(isA<Exception>()));
    });

    phoneTest(
      prepare: fingers,
      'are switched off when the enrolled ones change',
      (tester, rig) async {
        await rig.type(testPin);
        await tester.runAsync(rig.vault.enableBiometrics);
        rig.vault.lock();
        rig.phone.biometricFailure = const BiometricChanged();
        final result = await tester.runAsync(rig.vault.unlockWithBiometrics);
        expect(result, UnlockResult.biometricsChanged);
        expect(rig.vault.lockState!.biometrics, isNull);
        expect(rig.phone.deviceKey, isNull);
      },
    );
  });

  phoneTest('a photo is taken from the third wrong PIN, if wanted', (
    tester,
    rig,
  ) async {
    await tester.runAsync(() async {
      await rig.vault.setPhotographIntruders(true);
      await rig.vault.unlock('111112');
      await rig.vault.unlock('111113');
    });
    expect(rig.phone.photosTaken, 0);
    await tester.runAsync(() => rig.vault.unlock('111114'));
    await rig.settle();
    expect(rig.phone.photosTaken, 1);
  });

  phoneTest('strict mode keeps the vault shut on a rooted phone', (
    tester,
    rig,
  ) async {
    await tester.runAsync(
      () => rig.vault.prefer((p) => p.setRefuseHazards(true)),
    );
    final again = VaultController(
      device: rig.phone..found = {Hazard.rooted},
      fixedProfile: rig.vault.fixedProfile,
    );
    addTearDown(again.dispose);
    await tester.runAsync(again.start);
    expect(again.phase, Phase.refused);
  });
}
