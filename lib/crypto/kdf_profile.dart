import 'dart:typed_data';

import 'package:sodium/sodium_sumo.dart';

/// Argon2id cost parameters.
///
/// Parameters are written into every envelope header and authenticated as
/// additional data, so an attacker cannot rewrite a stored vault to use cheaper
/// settings and then brute-force it: tampering with the header breaks the tag.
///
/// A device that cannot afford [balanced] may write [interactive] envelopes and
/// still open them later on any device, because the cost lives in the file
/// rather than in the code.
final class KdfProfile {
  const KdfProfile({
    required this.opsLimit,
    required this.memLimitBytes,
    required this.label,
  });

  /// Iteration count (Argon2 time cost).
  final int opsLimit;

  /// Memory cost in bytes (Argon2 memory hardness — the parameter that
  /// actually defeats GPU and ASIC attackers).
  final int memLimitBytes;

  final String label;

  /// 64 MiB. Fallback for low-memory devices only.
  static const interactive = KdfProfile(
    opsLimit: 3,
    memLimitBytes: 64 * 1024 * 1024,
    label: 'interactive',
  );

  /// 128 MiB. For mid-range phones.
  static const standard = KdfProfile(
    opsLimit: 3,
    memLimitBytes: 128 * 1024 * 1024,
    label: 'standard',
  );

  /// 256 MiB. Expensive enough that large-scale offline guessing is
  /// uneconomic.
  static const balanced = KdfProfile(
    opsLimit: 4,
    memLimitBytes: 256 * 1024 * 1024,
    label: 'balanced',
  );

  /// 512 MiB. For users who accept a slower unlock.
  static const hardened = KdfProfile(
    opsLimit: 5,
    memLimitBytes: 512 * 1024 * 1024,
    label: 'hardened',
  );

  static const all = <KdfProfile>[interactive, standard, balanced, hardened];

  /// Total work, for estimating one profile's time from another's.
  int get _work => opsLimit * memLimitBytes;

  /// Picks the strongest profile this phone can run in [budget].
  ///
  /// Measured rather than guessed from the model name. A profile may use at
  /// most an eighth of [totalMemory], so unlocking never gets the app killed.
  static Future<KdfProfile> calibrate(
    SodiumSumo sodium, {
    required int totalMemory,
    Duration budget = const Duration(milliseconds: 900),
  }) async {
    final micros = await sodium.runIsolated<int>((_, _) {
      final watch = Stopwatch()..start();
      sodium.crypto.pwhash
          .callRaw(
            outLen: 32,
            password: Int8List(8),
            salt: Uint8List(sodium.crypto.pwhash.saltBytes),
            opsLimit: interactive.opsLimit,
            memLimit: interactive.memLimitBytes,
            alg: CryptoPwhashAlgorithm.argon2id13,
          )
          .dispose();
      return watch.elapsedMicroseconds;
    });
    return choose(
      baseline: Duration(microseconds: micros),
      totalMemory: totalMemory,
      budget: budget,
    );
  }

  static KdfProfile choose({
    required Duration baseline,
    required int totalMemory,
    required Duration budget,
  }) => all.lastWhere(
    (profile) =>
        profile.memLimitBytes <= totalMemory ~/ 8 &&
        baseline.inMicroseconds * profile._work ~/ interactive._work <=
            budget.inMicroseconds,
    orElse: () => interactive,
  );

  /// Rebuilds a profile from values read out of an envelope header.
  factory KdfProfile.fromStored({
    required int opsLimit,
    required int memLimitBytes,
  }) {
    for (final known in all) {
      if (known.opsLimit == opsLimit && known.memLimitBytes == memLimitBytes) {
        return known;
      }
    }
    return KdfProfile(
      opsLimit: opsLimit,
      memLimitBytes: memLimitBytes,
      label: 'custom',
    );
  }

  /// Rejects parameters below libsodium's own floor, so a malformed or hostile
  /// header cannot drive the KDF into a trivially cheap configuration.
  bool isAcceptable(SodiumSumo sodium) {
    final pw = sodium.crypto.pwhash;
    return opsLimit >= pw.opsLimitMin &&
        opsLimit <= pw.opsLimitMax &&
        memLimitBytes >= pw.memLimitMin &&
        memLimitBytes <= pw.memLimitMax &&
        opsLimit >= interactive.opsLimit &&
        memLimitBytes >= interactive.memLimitBytes;
  }

  @override
  String toString() =>
      'KdfProfile($label, ops=$opsLimit, mem=${memLimitBytes ~/ (1024 * 1024)}MiB)';
}
