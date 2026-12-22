import 'dart:convert';
import 'dart:typed_data';

import 'package:sodium/sodium_sumo.dart';

import 'crypto_errors.dart';
import 'sodium_context.dart';

/// A 128-bit recovery key, written as seven groups of four characters.
///
/// The code is a seed for an X25519 key pair. The vault stores only the public
/// half, so new secrets can be sealed to the recovery key at any time without
/// asking for the code again. 128 random bits need no password stretching.
///
/// The alphabet is Crockford base32: no I, L, O or U, and the look-alikes are
/// accepted when typed back in.
final class RecoveryCode {
  const RecoveryCode._(this._bytes);

  static const int _entropyLength = 16;
  static const int _symbolCount = 28;
  static const int groupCount = 7;
  static const String _alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
  static const String _domain = 'vaultx/recovery/v1';

  final Uint8List _bytes;

  static SodiumSumo get _sodium => SodiumContext.instance.sodium;

  factory RecoveryCode.generate() =>
      RecoveryCode._(_sodium.randombytes.buf(_entropyLength));

  /// Parses user input. Spaces, dashes and letter case are ignored.
  ///
  /// Throws [MalformedEnvelope] when the checksum does not match, which tells
  /// a typo apart from a wrong code before any decryption is attempted.
  factory RecoveryCode.parse(String input) {
    final symbols = input
        .toUpperCase()
        .replaceAll(RegExp(r'[\s\-]'), '')
        .replaceAll('O', '0')
        .replaceAll(RegExp('[IL]'), '1');
    if (symbols.length != _symbolCount) {
      throw const MalformedEnvelope('A recovery key has 28 characters.');
    }
    var bits = BigInt.zero;
    for (final symbol in symbols.split('')) {
      final value = _alphabet.indexOf(symbol);
      if (value < 0) {
        throw MalformedEnvelope('"$symbol" is not used in recovery keys.');
      }
      bits = (bits << 5) | BigInt.from(value);
    }
    final checksum = (bits & BigInt.from(0xFFF)).toInt();
    bits >>= 12;
    final bytes = Uint8List(_entropyLength);
    for (var i = _entropyLength - 1; i >= 0; i--) {
      bytes[i] = (bits & BigInt.from(0xFF)).toInt();
      bits >>= 8;
    }
    if (_checksumOf(bytes) != checksum) {
      throw const MalformedEnvelope('That recovery key has a typo in it.');
    }
    return RecoveryCode._(bytes);
  }

  /// The seven groups in reading order.
  List<String> get groups {
    var bits = BigInt.zero;
    for (final byte in _bytes) {
      bits = (bits << 8) | BigInt.from(byte);
    }
    bits = (bits << 12) | BigInt.from(_checksumOf(_bytes));
    final symbols = List<String>.filled(_symbolCount, '');
    for (var i = _symbolCount - 1; i >= 0; i--) {
      symbols[i] = _alphabet[(bits & BigInt.from(31)).toInt()];
      bits >>= 5;
    }
    return [
      for (var i = 0; i < _symbolCount; i += 4)
        symbols.sublist(i, i + 4).join(),
    ];
  }

  String get formatted => groups.join('-');

  /// Derives the X25519 key pair. The caller disposes the secret half.
  KeyPair keyPair() {
    final digest = _sodium.crypto.genericHash(
      message: Uint8List.fromList([...utf8.encode(_domain), ..._bytes]),
      outLen: _sodium.crypto.box.seedBytes,
    );
    final seed = SecureKey.fromList(_sodium, digest);
    digest.fillRange(0, digest.length, 0);
    try {
      return _sodium.crypto.box.seedKeyPair(seed);
    } finally {
      seed.dispose();
    }
  }

  void dispose() => _bytes.fillRange(0, _bytes.length, 0);

  static int _checksumOf(Uint8List bytes) {
    final digest = _sodium.crypto.genericHash(
      message: bytes,
      outLen: _sodium.crypto.genericHash.bytesMin,
    );
    return ((digest[0] << 8) | digest[1]) & 0xFFF;
  }
}
