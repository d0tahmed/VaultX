import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:sodium/sodium_sumo.dart';

import '../crypto/attempt_gate.dart';
import '../crypto/sodium_context.dart';

/// Time that cannot be moved by changing the phone's clock.
abstract interface class SteadyClock {
  /// Boot counter and milliseconds since that boot, sleep included.
  Future<({int boot, int elapsedMs})> now();
}

/// Signs that the phone's own protections may not hold.
enum Hazard { rooted, debugger, hooked, emulator }

/// Something went wrong reaching the biometric key.
sealed class BiometricFailure implements Exception {
  const BiometricFailure();
}

final class BiometricCancelled extends BiometricFailure {
  const BiometricCancelled();
}

/// Too many mismatches. The sensor is disabled for a while.
final class BiometricLockedOut extends BiometricFailure {
  const BiometricLockedOut();
}

/// A fingerprint or face was added or removed, so Android destroyed the key.
///
/// This is deliberate: someone who enrols their own finger must not inherit
/// access to the vault.
final class BiometricChanged extends BiometricFailure {
  const BiometricChanged();
}

final class BiometricUnavailable extends BiometricFailure {
  const BiometricUnavailable();
}

/// A photo or video the user picked, still outside the vault.
final class PickedMedia {
  const PickedMedia({
    required this.uri,
    required this.name,
    required this.mimeType,
    required this.thumbnail,
    required this.durationMs,
  });

  final String uri;
  final String name;
  final String mimeType;
  final Uint8List? thumbnail;
  final int? durationMs;

  bool get isVideo => mimeType.startsWith('video/');
}

/// Everything VaultX asks of Android, over one channel.
///
/// The app carries no third-party plugins for storage, camera, pickers or
/// biometrics, so there is no code between these calls and the platform that
/// is not in this repository.
class Device implements AttemptGate, SteadyClock {
  Device() {
    _channel.setMethodCallHandler(_onCall);
  }

  static const _channel = MethodChannel('vaultx/device');

  /// Serves decrypted ranges to the video player. See `SealedMediaProvider`.
  Future<Uint8List> Function(String token, int offset, int count)? onMediaRead;

  /// Fired when the screen turns off, ahead of the app lifecycle events.
  VoidCallback? onScreenOff;

  Future<Object?> _onCall(MethodCall call) async {
    switch (call.method) {
      case 'media.read':
        final args = call.arguments as Map;
        return onMediaRead?.call(
          args['token'] as String,
          args['offset'] as int,
          args['count'] as int,
        );
      case 'screenOff':
        onScreenOff?.call();
    }
    return null;
  }

  // ------------------------------------------------------------------ system

  Future<({String vault, String legacy})> paths() async {
    final map = await _map('system.paths');
    return (vault: map['vault']! as String, legacy: map['legacy']! as String);
  }

  Future<({int totalMemory, bool lowEnd, int sdk})> hardware() async {
    final map = await _map('system.hardware');
    return (
      totalMemory: map['totalMemory']! as int,
      lowEnd: map['lowEnd']! as bool,
      sdk: map['sdk']! as int,
    );
  }

  Future<Set<Hazard>> hazards() async {
    final found = await _channel.invokeListMethod<String>('system.hazards');
    return {
      for (final hazard in Hazard.values)
        if (found?.contains(hazard.name) ?? false) hazard,
    };
  }

  @override
  Future<({int boot, int elapsedMs})> now() async {
    final map = await _map('system.clock');
    return (boot: map['boot']! as int, elapsedMs: map['elapsed']! as int);
  }

  /// Copies [secret], hides it from the clipboard preview and clears it again.
  Future<void> copySecret(String secret, Duration clearAfter) =>
      _channel.invokeMethod<void>('clipboard.copy', {
        'text': secret,
        'clearAfter': clearAfter.inMilliseconds,
      });

  Future<void> openUrl(String url) =>
      _channel.invokeMethod<void>('system.openUrl', {'url': url});

  /// Removes what v3 left in secure storage, the raw PIN included.
  Future<void> purgeLegacySecrets() =>
      _channel.invokeMethod<void>('system.purgeLegacy');

  // ------------------------------------------------------------ attempt gate

  @override
  Future<GateStrength> strength() async {
    final name = await _channel.invokeMethod<String>('gate.strength');
    return GateStrength.values.byName(name!);
  }

  @override
  Future<void> provision(String alias, Uint8List key) => _gate(
    () => _channel.invokeMethod<void>('gate.provision', {
      'alias': alias,
      'key': key,
    }),
  );

  @override
  Future<Uint8List> spend(String alias, Uint8List message, int rounds) =>
      _gate(() async {
        final answer = await _channel.invokeMethod<Uint8List>('gate.spend', {
          'alias': alias,
          'message': message,
          'rounds': rounds,
        });
        return _own(answer!);
      });

  @override
  Future<void> destroy(String alias) => _gate(
    () => _channel.invokeMethod<void>('gate.destroy', {'alias': alias}),
  );

  @override
  Future<List<String>> aliases() async =>
      await _channel.invokeListMethod<String>('gate.aliases') ?? const [];

  Future<T> _gate<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on PlatformException catch (e) {
      if (e.code == 'spent') throw const AttemptKeySpent();
      throw AttemptGateUnavailable(e.message ?? e.code);
    }
  }

  // --------------------------------------------------------------- biometric

  Future<bool> biometricsReady() async =>
      await _channel.invokeMethod<bool>('biometric.ready') ?? false;

  /// Creates a device key. The caller owns and disposes [SecureKey].
  Future<({SecureKey key, Uint8List wrapped, Uint8List iv})>
  enrolBiometrics() => _biometric(() async {
    final map = await _map('biometric.enrol');
    return (
      key: _secure(map['key']! as Uint8List),
      wrapped: map['wrapped']! as Uint8List,
      iv: map['iv']! as Uint8List,
    );
  });

  Future<SecureKey> unlockBiometrics(Uint8List wrapped, Uint8List iv) =>
      _biometric(() async {
        final key = await _channel.invokeMethod<Uint8List>('biometric.unlock', {
          'wrapped': wrapped,
          'iv': iv,
        });
        return _secure(key!);
      });

  Future<void> forgetBiometrics() =>
      _channel.invokeMethod<void>('biometric.forget');

  Future<T> _biometric<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on PlatformException catch (e) {
      throw switch (e.code) {
        'cancelled' => const BiometricCancelled(),
        'lockout' => const BiometricLockedOut(),
        'changed' => const BiometricChanged(),
        _ => const BiometricUnavailable(),
      };
    }
  }

  // ------------------------------------------------------------------- files

  /// Opens the system photo picker. Needs no storage permission.
  Future<List<PickedMedia>> pickMedia() async {
    final picked = await _channel.invokeListMethod<Map<Object?, Object?>>(
      'media.pick',
    );
    return [
      for (final item in picked ?? const <Map<Object?, Object?>>[])
        PickedMedia(
          uri: item['uri']! as String,
          name: item['name'] as String? ?? '',
          mimeType: item['mime'] as String? ?? 'application/octet-stream',
          thumbnail: switch (item['thumbnail']) {
            final Uint8List bytes => _own(bytes),
            _ => null,
          },
          durationMs: item['duration'] as int?,
        ),
    ];
  }

  /// Streams a picked file. No plaintext copy is written to app storage.
  Stream<Uint8List> read(String uri) async* {
    final handle = await _channel.invokeMethod<int>('stream.open', {
      'uri': uri,
    });
    try {
      while (true) {
        final piece = await _channel.invokeMethod<Uint8List>('stream.read', {
          'handle': handle,
        });
        if (piece == null || piece.isEmpty) return;
        yield _own(piece);
      }
    } finally {
      await _channel.invokeMethod<void>('stream.close', {'handle': handle});
    }
  }

  /// Asks where to save, then writes [content] there. False if cancelled.
  Future<bool> saveAs({
    required String name,
    required String mimeType,
    required Stream<Uint8List> content,
  }) async {
    final uri = await _channel.invokeMethod<String>('file.create', {
      'name': name,
      'mime': mimeType,
    });
    if (uri == null) return false;
    final handle = await _channel.invokeMethod<int>('stream.create', {
      'uri': uri,
    });
    try {
      await for (final piece in content) {
        await _channel.invokeMethod<void>('stream.write', {
          'handle': handle,
          'bytes': piece,
        });
      }
    } finally {
      await _channel.invokeMethod<void>('stream.close', {'handle': handle});
    }
    return true;
  }

  /// Asks for a file and returns its content. Null if cancelled.
  Future<Uint8List?> openFile({int maxBytes = 64 * 1024 * 1024}) async {
    final uri = await _channel.invokeMethod<String>('file.open');
    if (uri == null) return null;
    final builder = BytesBuilder(copy: false);
    await for (final piece in read(uri)) {
      builder.add(piece);
      if (builder.length > maxBytes) {
        throw const FormatException('That file is too large to be a backup.');
      }
    }
    return builder.takeBytes();
  }

  /// Registers a video for playback and returns the URI the player opens.
  Future<Uri> shareWithPlayer({
    required String token,
    required int length,
    required String mimeType,
  }) async => Uri.parse(
    (await _channel.invokeMethod<String>('media.register', {
      'token': token,
      'length': length,
      'mime': mimeType,
    }))!,
  );

  Future<void> stopSharing(String token) =>
      _channel.invokeMethod<void>('media.unregister', {'token': token});

  // ------------------------------------------------------------------ camera

  Future<bool> requestCamera() async =>
      await _channel.invokeMethod<bool>('camera.request') ?? false;

  /// Takes one front-camera photo into memory. Null if that is not possible.
  Future<Uint8List?> takePhoto() async {
    try {
      final photo = await _channel.invokeMethod<Uint8List>('camera.shoot');
      return photo == null ? null : _own(photo);
    } on PlatformException {
      return null;
    }
  }

  // --------------------------------------------------------------- internals

  Future<Map<String, Object?>> _map(String method) async =>
      (await _channel.invokeMapMethod<String, Object?>(method))!;

  /// Flutter hands out what arrives from Android as read-only memory. Everything
  /// past this class expects to be able to overwrite its bytes after use.
  static Uint8List _own(Uint8List received) => Uint8List.fromList(received);

  static SecureKey _secure(Uint8List received) =>
      SecureKey.fromList(SodiumContext.instance.sodium, received);
}
