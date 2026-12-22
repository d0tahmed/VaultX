import 'dart:convert';
import 'dart:typed_data';

import 'package:sodium/sodium_sumo.dart';

import 'attempt_gate.dart';
import 'crypto_errors.dart';
import 'kdf_profile.dart';
import 'secure_envelope.dart';
import 'sodium_context.dart';

/// How the secret was typed, so the lock screen can show the right input.
enum SecretKind { pin, passphrase }

/// The secret was wrong. One attempt key has been destroyed.
final class WrongSecret implements Exception {
  const WrongSecret(this.attemptsLeft);
  final int attemptsLeft;
  @override
  String toString() => 'WrongSecret: $attemptsLeft attempts left';
}

/// The last attempt was wrong. This lock can never be opened by its PIN again.
final class AttemptsExhausted implements Exception {
  const AttemptsExhausted();
  @override
  String toString() => 'AttemptsExhausted';
}

/// The keystore has no attempt keys left to answer with, and this call did not
/// use one up. The phone may have reset its keystore, so nothing is erased:
/// the owner still has a fingerprint or the recovery key.
final class AttemptKeysLost implements Exception {
  const AttemptKeysLost();
  @override
  String toString() => 'AttemptKeysLost';
}

/// One remaining attempt: a copy of the protected key, sealed under a
/// single-use keystore key.
final class Rung {
  const Rung({required this.alias, required this.rounds, required this.sealed});

  final String alias;
  final int rounds;
  final Uint8List sealed;

  Map<String, Object?> toJson() => {
    'a': alias,
    'r': rounds,
    's': base64.encode(sealed),
  };

  factory Rung.fromJson(Map<Object?, Object?> json) {
    final alias = json['a'];
    final rounds = json['r'];
    final sealed = json['s'];
    if (alias is! String || rounds is! int || sealed is! String) {
      throw const MalformedEnvelope('Attempt record is damaged.');
    }
    if (rounds < 1 || rounds > 1024) {
      throw const UnsupportedEnvelope('Attempt record has a bad round count.');
    }
    return Rung(
      alias: alias,
      rounds: rounds,
      sealed: _decode(sealed, 'Attempt record'),
    );
  }
}

/// A 32-byte key protected by a PIN, with a fixed number of tries.
///
/// ```text
///   stretched = Argon2id(secret, salt)
///   answer    = HMAC(K_i, id || salt || cost || stretched)     in the keystore
///   sealed_i  = XChaCha20-Poly1305(answer, protected key)
/// ```
///
/// `K_i` exists only in the keystore and dies when it answers. Eight rungs
/// means eight guesses, whatever the app around them has been patched to do.
final class PinLock {
  const PinLock({
    required this.id,
    required this.salt,
    required this.profile,
    required this.kind,
    required this.length,
    required this.rungs,
  });

  final Uint8List id;
  final Uint8List salt;
  final KdfProfile profile;
  final SecretKind kind;

  /// Digits in the PIN, so the keypad knows when it is complete. Zero for a
  /// passphrase, whose length is nobody's business.
  final int length;

  final List<Rung> rungs;

  int get attemptsLeft => rungs.length;

  PinLock withRungs(List<Rung> next) => PinLock(
    id: id,
    salt: salt,
    profile: profile,
    kind: kind,
    length: length,
    rungs: List.unmodifiable(next),
  );

  Map<String, Object?> toJson() => {
    'id': base64.encode(id),
    'salt': base64.encode(salt),
    'ops': profile.opsLimit,
    'mem': profile.memLimitBytes,
    'kind': kind.name,
    'len': length,
    'rungs': [for (final rung in rungs) rung.toJson()],
  };

  factory PinLock.fromJson(Object? json) {
    if (json is! Map) throw const MalformedEnvelope('PIN lock is missing.');
    final id = json['id'], salt = json['salt'];
    final ops = json['ops'], mem = json['mem'], length = json['len'];
    final rungs = json['rungs'];
    if (id is! String ||
        salt is! String ||
        ops is! int ||
        mem is! int ||
        length is! int ||
        rungs is! List) {
      throw const MalformedEnvelope('PIN lock is damaged.');
    }
    return PinLock(
      id: _decode(id, 'PIN lock'),
      salt: _decode(salt, 'PIN lock'),
      profile: KdfProfile.fromStored(opsLimit: ops, memLimitBytes: mem),
      kind: json['kind'] == SecretKind.passphrase.name
          ? SecretKind.passphrase
          : SecretKind.pin,
      length: length,
      rungs: List.unmodifiable([
        for (final rung in rungs)
          if (rung is Map)
            Rung.fromJson(rung)
          else
            throw const MalformedEnvelope('Attempt record is damaged.'),
      ]),
    );
  }
}

/// What a correct secret yields. The caller owns and disposes both keys.
final class PinLockOpened {
  const PinLockOpened({
    required this.lock,
    required this.key,
    required this.stretched,
  });

  /// The lock with the used rung removed. Persist it, then [PinLocksmith.refill].
  final PinLock lock;
  final SecureKey key;

  /// Argon2id output, kept only long enough to refill the used rung.
  final SecureKey stretched;

  void dispose() {
    key.dispose();
    stretched.dispose();
  }
}

/// Creates, opens and refills [PinLock]s.
final class PinLocksmith {
  const PinLocksmith({
    required this.gate,
    required this.scope,
    this.attempts = 8,
  });

  final AttemptGate gate;

  /// Alias prefix, so the vault PIN and the media PIN never share keys.
  final String scope;
  final int attempts;

  /// Keystore round trips per guess where keys cannot be single-use.
  static const int _appEnforcedRounds = 24;

  static SodiumSumo get _sodium => SodiumContext.instance.sodium;

  Future<PinLock> create({
    required Uint8List secret,
    required SecretKind kind,
    required SecureKey protect,
    required KdfProfile profile,
  }) async {
    final blank = PinLock(
      id: _sodium.randombytes.buf(16),
      salt: _sodium.randombytes.buf(_sodium.crypto.pwhash.saltBytes),
      profile: profile,
      kind: kind,
      length: kind == SecretKind.pin ? secret.length : 0,
      rungs: const [],
    );
    final stretched = await _stretch(blank, secret);
    try {
      return await refill(lock: blank, stretched: stretched, protect: protect);
    } finally {
      stretched.dispose();
    }
  }

  /// Tries [secret] once.
  ///
  /// The attempt is spent before the answer is known, so killing the app
  /// mid-check does not give the attempt back. [persist] is called with the
  /// shortened lock before this method reports success or failure.
  Future<PinLockOpened> open({
    required PinLock lock,
    required Uint8List secret,
    required Future<void> Function(PinLock) persist,
  }) async {
    if (lock.rungs.isEmpty) throw const AttemptKeysLost();
    if (!lock.profile.isAcceptable(_sodium)) {
      throw UnsupportedEnvelope(
        'Refusing weakened settings (${lock.profile}).',
      );
    }
    final stretched = await _stretch(lock, secret);
    var handedOver = false;
    try {
      final message = _message(lock, stretched);
      var remaining = lock.rungs.toList();
      Uint8List? answer;
      late Rung used;
      while (remaining.isNotEmpty) {
        used = remaining.first;
        remaining = remaining.sublist(1);
        try {
          answer = await gate.spend(used.alias, message, used.rounds);
          break;
        } on AttemptKeySpent {
          // Used in an earlier run that never got to write the file.
        }
      }
      message.fillRange(0, message.length, 0);
      final shortened = lock.withRungs(remaining);
      await persist(shortened);
      if (answer == null) throw const AttemptKeysLost();

      final key = _tryOpen(used, answer);
      if (key == null) {
        if (remaining.isEmpty) throw const AttemptsExhausted();
        throw WrongSecret(remaining.length);
      }
      handedOver = true;
      return PinLockOpened(lock: shortened, key: key, stretched: stretched);
    } finally {
      if (!handedOver) stretched.dispose();
    }
  }

  /// Tops the lock back up to [attempts] rungs.
  Future<PinLock> refill({
    required PinLock lock,
    required SecureKey stretched,
    required SecureKey protect,
  }) async {
    final rounds = await gate.strength() == GateStrength.app
        ? _appEnforcedRounds
        : 1;
    final rungs = lock.rungs.toList();
    final message = _message(lock, stretched);
    try {
      while (rungs.length < attempts) {
        final alias = '$scope.${_sodium.bin2hex(_sodium.randombytes.buf(8))}';
        final attemptKey = _sodium.randombytes.buf(32);
        final answer = AttemptGate.chain(attemptKey, message, rounds);
        final wrapping = SecureKey.fromList(_sodium, answer);
        try {
          final sealed = protect.runUnlockedSync(
            (bytes) =>
                SecureEnvelope.sealWithKey(key: wrapping, plaintext: bytes),
          );
          await gate.provision(alias, attemptKey);
          rungs.add(Rung(alias: alias, rounds: rounds, sealed: sealed));
        } finally {
          wrapping.dispose();
          answer.fillRange(0, answer.length, 0);
          attemptKey.fillRange(0, attemptKey.length, 0);
        }
      }
    } finally {
      message.fillRange(0, message.length, 0);
    }
    return lock.withRungs(rungs);
  }

  /// Destroys every keystore key this lock does not reference.
  ///
  /// Called after the new lock is safely on disk: replaced PINs and crashed
  /// refills leave keys behind, and an old PIN must not keep working.
  Future<void> sweep(PinLock? keep) async {
    final wanted = {
      for (final rung in keep?.rungs ?? const <Rung>[]) rung.alias,
    };
    for (final alias in await gate.aliases()) {
      if (alias.startsWith('$scope.') && !wanted.contains(alias)) {
        await gate.destroy(alias);
      }
    }
  }

  SecureKey? _tryOpen(Rung rung, Uint8List answer) {
    final wrapping = SecureKey.fromList(_sodium, answer);
    answer.fillRange(0, answer.length, 0);
    Uint8List? bytes;
    try {
      bytes = SecureEnvelope.openWithKey(key: wrapping, envelope: rung.sealed);
      return SecureKey.fromList(_sodium, bytes);
    } on AuthenticationFailure {
      return null;
    } finally {
      wrapping.dispose();
      bytes?.fillRange(0, bytes.length, 0);
    }
  }

  Uint8List _message(PinLock lock, SecureKey stretched) =>
      stretched.runUnlockedSync(
        (bytes) => attemptMessage(
          lockId: lock.id,
          salt: lock.salt,
          opsLimit: lock.profile.opsLimit,
          memLimit: lock.profile.memLimitBytes,
          stretched: bytes,
        ),
      );

  /// Runs Argon2id on its own isolate so the lock screen keeps animating.
  static Future<SecureKey> _stretch(PinLock lock, Uint8List secret) async {
    final sodium = _sodium;
    final salt = lock.salt;
    final ops = lock.profile.opsLimit;
    final mem = lock.profile.memLimitBytes;
    final held = SecureKey.fromList(sodium, secret);
    try {
      return await sodium.runIsolated<SecureKey>(
        (keys, _) => keys.single.runUnlockedSync(
          (bytes) => sodium.crypto.pwhash.callRaw(
            outLen: 32,
            password: Int8List.view(
              bytes.buffer,
              bytes.offsetInBytes,
              bytes.length,
            ),
            salt: salt,
            opsLimit: ops,
            memLimit: mem,
            alg: CryptoPwhashAlgorithm.argon2id13,
          ),
        ),
        secureKeys: [held],
      );
    } finally {
      held.dispose();
    }
  }
}

Uint8List _decode(String value, String what) {
  try {
    return base64.decode(value);
  } on FormatException {
    throw MalformedEnvelope('$what is not valid base64.');
  }
}
