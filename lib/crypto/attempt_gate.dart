import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hash;

/// Where the limit on wrong PINs is actually enforced on this phone.
enum GateStrength {
  /// The security chip destroys each attempt key itself. Root does not help.
  hardware,

  /// The Android keystore service destroys each attempt key. A patched app
  /// cannot get around it; full root might.
  system,

  /// Android 11 and older cannot make single-use keys. The keys still never
  /// leave the phone, so guessing cannot be moved to a faster machine.
  app,
}

/// The attempt key was already used, or never existed.
final class AttemptKeySpent implements Exception {
  const AttemptKeySpent();
  @override
  String toString() => 'AttemptKeySpent';
}

/// The keystore refused for a reason unrelated to the PIN.
final class AttemptGateUnavailable implements Exception {
  const AttemptGateUnavailable(this.message);
  final String message;
  @override
  String toString() => 'AttemptGateUnavailable: $message';
}

/// Holds single-use HMAC keys inside the platform keystore.
///
/// This is what makes the wrong-PIN limit real. Checking a PIN requires an
/// HMAC under a key only the keystore holds, and the keystore destroys that
/// key as it answers. There is no counter in the app to reset, no comparison
/// to patch out and nothing to brute-force on another machine: when the keys
/// are gone, the PIN no longer opens anything.
abstract interface class AttemptGate {
  Future<GateStrength> strength();

  /// Moves [key] into the keystore under [alias], usable exactly once.
  Future<void> provision(String alias, Uint8List key);

  /// Computes the HMAC chain for [message] and destroys the key.
  ///
  /// Throws [AttemptKeySpent] if the key is already gone.
  Future<Uint8List> spend(String alias, Uint8List message, int rounds);

  Future<void> destroy(String alias);

  /// Every alias currently held, spent keys excluded.
  Future<List<String>> aliases();

  /// The same HMAC chain in software, for sealing a rung before its key is
  /// handed to the keystore.
  static Uint8List chain(Uint8List key, Uint8List message, int rounds) {
    final mac = hash.Hmac(hash.sha256, key);
    var block = message;
    for (var i = 0; i < rounds; i++) {
      block = Uint8List.fromList(mac.convert(block).bytes);
    }
    return block;
  }
}

/// In-memory gate for tests. Mirrors keystore behaviour, including the part
/// where a key vanishes as it is used.
final class InMemoryAttemptGate implements AttemptGate {
  final Map<String, Uint8List> _keys = {};

  /// Every message ever answered, so tests can count real guesses.
  int answered = 0;

  @override
  Future<GateStrength> strength() async => GateStrength.app;

  @override
  Future<void> provision(String alias, Uint8List key) async =>
      _keys[alias] = Uint8List.fromList(key);

  @override
  Future<Uint8List> spend(String alias, Uint8List message, int rounds) async {
    final key = _keys.remove(alias);
    if (key == null) throw const AttemptKeySpent();
    answered++;
    return AttemptGate.chain(key, message, rounds);
  }

  @override
  Future<void> destroy(String alias) async => _keys.remove(alias);

  @override
  Future<List<String>> aliases() async => _keys.keys.toList();
}

/// Builds a message with every parameter bound in, so that none of them can be
/// swapped without changing the answer.
Uint8List attemptMessage({
  required Uint8List lockId,
  required Uint8List salt,
  required int opsLimit,
  required int memLimit,
  required Uint8List stretched,
}) {
  final cost = ByteData(8)
    ..setUint32(0, opsLimit, Endian.little)
    ..setUint32(4, memLimit, Endian.little);
  return Uint8List.fromList([
    ...utf8.encode('vaultx/attempt/v1'),
    ...lockId,
    ...salt,
    ...cost.buffer.asUint8List(),
    ...stretched,
  ]);
}
