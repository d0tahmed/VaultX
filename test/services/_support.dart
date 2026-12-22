import 'dart:io';

import 'package:vaultx/crypto/attempt_gate.dart';
import 'package:vaultx/crypto/kdf_profile.dart';
import 'package:vaultx/crypto/pin_lock.dart';
import 'package:vaultx/crypto/recovery_code.dart';
import 'package:vaultx/models/vault_document.dart';
import 'package:vaultx/platform/device.dart';
import 'package:vaultx/services/preferences.dart';
import 'package:vaultx/services/vault_service.dart';

import '../crypto/_support.dart';

const cheap = KdfProfile.interactive;

final class FakeClock implements SteadyClock {
  int boot = 1;
  int elapsedMs = 1000;

  @override
  Future<({int boot, int elapsedMs})> now() async =>
      (boot: boot, elapsedMs: elapsedMs);
}

/// A vault service over a temporary directory and an in-memory keystore.
final class Bench {
  Bench._(this.root, this.gate, this.clock, this.preferences, this.service);

  final Directory root;

  /// Unused when [open] was given a keystore of its own.
  final InMemoryAttemptGate gate;
  final FakeClock clock;
  final Preferences preferences;
  final VaultService service;
  late RecoveryCode recovery;

  static Future<Bench> open({
    int attempts = 3,
    int waitingFrom = 99,
    AttemptGate? keystore,
  }) async {
    final root = Directory.systemTemp.createTempSync('vaultx_test');
    final gate = InMemoryAttemptGate();
    final clock = FakeClock();
    final preferences = await Preferences.load(root);
    return Bench._(
      root,
      gate,
      clock,
      preferences,
      VaultService(
        root: root,
        gate: keystore ?? gate,
        clock: clock,
        preferences: preferences,
        attempts: attempts,
        attemptsBeforeWaiting: waitingFrom,
      ),
    );
  }

  Future<VaultSession> create({
    String pin = '482913',
    VaultDocument? document,
  }) {
    recovery = RecoveryCode.generate();
    return service.create(
      secret: secretOf(pin),
      kind: SecretKind.pin,
      recovery: recovery,
      profile: cheap,
      document: document,
    );
  }

  void close() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  }
}
