import 'dart:convert';
import 'dart:typed_data';

import 'package:sodium/sodium_sumo.dart';

import 'sodium_context.dart';

/// Derives every working key from a single master key.
///
/// The master key is random, 256-bit, and generated once when the vault is
/// created. It is never derived from the PIN — the PIN only ever unwraps it.
/// That indirection makes changing a PIN a re-wrap instead of a re-encryption.
///
/// Subkeys come from `crypto_kdf` (keyed BLAKE2b). Compromise of one subkey
/// does not expose its siblings or the master key.
final class KeyHierarchy {
  KeyHierarchy(this._masterKey);

  /// libsodium requires exactly 8 bytes of context.
  static const String _context = 'VaultX_1';

  static const int _vaultDataSubkey = 1;
  static const int _mediaWrapSubkey = 2;
  static const int _logSubkey = 3;
  static const int _entrySubkey = 5;
  static const int _fingerprintSubkey = 6;

  final SecureKey _masterKey;

  static SodiumSumo get _sodium => SodiumContext.instance.sodium;

  /// The raw master key. Callers must not persist this unwrapped.
  SecureKey get masterKey => _masterKey;

  /// Protects the vault document.
  SecureKey deriveVaultDataKey() => _derive(_vaultDataSubkey);

  /// Wraps the media root key while no separate media PIN is set.
  SecureKey deriveMediaWrapKey() => _derive(_mediaWrapSubkey);

  /// X25519 pair for the access log. The public half lives in the keyring.
  KeyPair deriveLogKeyPair() {
    final seed = _derive(_logSubkey);
    try {
      return _sodium.crypto.box.seedKeyPair(seed);
    } finally {
      seed.dispose();
    }
  }

  /// Protects one entry's password and notes.
  ///
  /// These are sealed a second time inside the vault document, so unlocking
  /// the vault brings names and usernames into memory but not passwords. Each
  /// one is opened only when it is shown or copied.
  SecureKey deriveEntryKey(String entryId) {
    final root = _derive(_entrySubkey);
    try {
      return deriveNamed(root, entryId);
    } finally {
      root.dispose();
    }
  }

  /// Keyed fingerprint used to spot reused passwords without opening them.
  Uint8List fingerprint(Uint8List secret) {
    final key = _derive(_fingerprintSubkey);
    try {
      return _sodium.crypto.genericHash(message: secret, key: key, outLen: 16);
    } finally {
      key.dispose();
    }
  }

  /// Returns a key unique to [name], derived from [root].
  ///
  /// Nothing extra has to be stored, and recovering one derived key reveals
  /// nothing about any other.
  static SecureKey deriveNamed(SecureKey root, String name) {
    final digest = _sodium.crypto.genericHash(
      message: Uint8List.fromList(utf8.encode(name)),
      key: root,
      outLen: 32,
    );
    try {
      return SecureKey.fromList(_sodium, digest);
    } finally {
      digest.fillRange(0, digest.length, 0);
    }
  }

  SecureKey _derive(int subkeyId) => _sodium.crypto.kdf.deriveFromKey(
    masterKey: _masterKey,
    context: _context,
    subkeyId: BigInt.from(subkeyId),
    subkeyLen: 32,
  );

  /// Generates a fresh random master key for a brand-new vault.
  static SecureKey generateMasterKey() => _sodium.crypto.kdf.keygen();

  /// Wipes the master key from locked memory.
  void dispose() => _masterKey.dispose();
}
