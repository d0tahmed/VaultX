import 'dart:convert';
import 'dart:typed_data';

import 'package:sodium/sodium_sumo.dart';

import 'crypto_errors.dart';
import 'key_hierarchy.dart';
import 'pin_lock.dart';
import 'recovery_code.dart';
import 'secure_envelope.dart';
import 'sodium_context.dart';

/// Biometric copy of the master key.
///
/// [wrapped] is a random device key encrypted by a keystore key that only a
/// live strong biometric can use; [sealed] is the master key under that device
/// key. The PIN is not involved and is not stored.
final class BiometricSlot {
  const BiometricSlot({
    required this.wrapped,
    required this.iv,
    required this.sealed,
  });

  final Uint8List wrapped;
  final Uint8List iv;
  final Uint8List sealed;
}

/// The wrapped copies of the master key, and nothing else.
///
/// Three independent ways in, each strong on its own:
///
///  * [pin]       a [PinLock]: Argon2id plus single-use keystore keys;
///  * [biometric] a device key the keystore releases only to a live match;
///  * [recovery]  a sealed box only the 128-bit recovery key can open.
///
/// The file is not secret. Copying it off the phone gives an attacker nothing
/// to guess against, because the first two need this phone's keystore and the
/// third has no guessable input.
final class VaultKeyring {
  const VaultKeyring({
    required this.pin,
    required this.recovery,
    required this.logPublicKey,
    this.biometric,
  });

  static const int formatVersion = 2;
  static const int _masterKeyLength = 32;

  final PinLock pin;
  final Uint8List recovery;
  final BiometricSlot? biometric;

  /// Lets the lock screen write entries to the access log that only the
  /// unlocked vault can read back.
  final Uint8List logPublicKey;

  static SodiumSumo get _sodium => SodiumContext.instance.sodium;

  VaultKeyring copyWith({
    PinLock? pin,
    Uint8List? recovery,
    BiometricSlot? Function()? biometric,
  }) => VaultKeyring(
    pin: pin ?? this.pin,
    recovery: recovery ?? this.recovery,
    biometric: biometric == null ? this.biometric : biometric(),
    logPublicKey: logPublicKey,
  );

  // ---------------------------------------------------------------- recovery

  /// Seals the master key to [code]'s public half.
  static Uint8List sealForRecovery(SecureKey masterKey, RecoveryCode code) {
    final pair = code.keyPair();
    try {
      return masterKey.runUnlockedSync(
        (bytes) =>
            _sodium.crypto.box.seal(message: bytes, publicKey: pair.publicKey),
      );
    } finally {
      pair.secretKey.dispose();
    }
  }

  KeyHierarchy openWithRecovery(RecoveryCode code) {
    final pair = code.keyPair();
    Uint8List? bytes;
    try {
      bytes = _sodium.crypto.box.sealOpen(
        cipherText: recovery,
        publicKey: pair.publicKey,
        secretKey: pair.secretKey,
      );
      return _hierarchyOf(bytes);
    } on SodiumException {
      throw const AuthenticationFailure();
    } finally {
      pair.secretKey.dispose();
      bytes?.fillRange(0, bytes.length, 0);
    }
  }

  // --------------------------------------------------------------- biometric

  static Uint8List sealForDevice(SecureKey masterKey, SecureKey deviceKey) =>
      masterKey.runUnlockedSync(
        (bytes) => SecureEnvelope.sealWithKey(key: deviceKey, plaintext: bytes),
      );

  KeyHierarchy openWithDeviceKey(SecureKey deviceKey) {
    final slot = biometric;
    if (slot == null) throw const KeyUnavailable('Fingerprint unlock is off.');
    final bytes = SecureEnvelope.openWithKey(
      key: deviceKey,
      envelope: slot.sealed,
    );
    try {
      return _hierarchyOf(bytes);
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  }

  // ------------------------------------------------------------------- codec

  Uint8List encode() => Uint8List.fromList(
    utf8.encode(
      json.encode({
        'v': formatVersion,
        'pin': pin.toJson(),
        'recovery': base64.encode(recovery),
        'log': base64.encode(logPublicKey),
        if (biometric case final slot?)
          'bio': {
            'wrapped': base64.encode(slot.wrapped),
            'iv': base64.encode(slot.iv),
            'sealed': base64.encode(slot.sealed),
          },
      }),
    ),
  );

  static VaultKeyring decode(Uint8List bytes) {
    final Object? root;
    try {
      root = json.decode(utf8.decode(bytes));
    } on FormatException {
      throw const MalformedEnvelope('Keyring is not readable.');
    }
    if (root is! Map) throw const MalformedEnvelope('Keyring is damaged.');
    if (root['v'] != formatVersion) {
      throw UnsupportedEnvelope('Keyring version ${root['v']} is unknown.');
    }
    final bio = root['bio'];
    return VaultKeyring(
      pin: PinLock.fromJson(root['pin']),
      recovery: _bytes(root, 'recovery'),
      logPublicKey: _bytes(root, 'log'),
      biometric: bio is Map
          ? BiometricSlot(
              wrapped: _bytes(bio, 'wrapped'),
              iv: _bytes(bio, 'iv'),
              sealed: _bytes(bio, 'sealed'),
            )
          : null,
    );
  }

  static Uint8List _bytes(Map<Object?, Object?> from, String field) {
    final value = from[field];
    if (value is! String) throw MalformedEnvelope('Keyring has no "$field".');
    try {
      return base64.decode(value);
    } on FormatException {
      throw MalformedEnvelope('Keyring field "$field" is damaged.');
    }
  }

  static KeyHierarchy _hierarchyOf(Uint8List bytes) {
    if (bytes.length != _masterKeyLength) {
      throw const MalformedEnvelope('Master key has the wrong size.');
    }
    return KeyHierarchy(SecureKey.fromList(_sodium, bytes));
  }
}
