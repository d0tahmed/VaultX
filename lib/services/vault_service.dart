import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:sodium/sodium_sumo.dart';

import '../crypto/attempt_gate.dart';
import '../crypto/crypto_errors.dart';
import '../crypto/kdf_profile.dart';
import '../crypto/key_hierarchy.dart';
import '../crypto/media_cipher.dart';
import '../crypto/pin_lock.dart';
import '../crypto/recovery_code.dart';
import '../crypto/secure_envelope.dart';
import '../crypto/shredder.dart';
import '../crypto/sodium_context.dart';
import '../crypto/vault_keyring.dart';
import '../models/vault_document.dart';
import '../platform/device.dart';
import 'preferences.dart';

/// The last attempt was wrong and the vault has been erased.
final class VaultErased implements Exception {
  const VaultErased();
}

/// Too many wrong attempts in a row; wait before the next one.
final class CoolingDown implements Exception {
  const CoolingDown(this.remaining);
  final Duration remaining;
}

/// An unlocked vault. Holds live key material and must be disposed.
final class VaultSession {
  VaultSession(this._keys);

  final KeyHierarchy _keys;
  SecureKey? _mediaRoot;
  bool _disposed = false;

  KeyHierarchy get keys {
    if (_disposed) throw const KeyUnavailable();
    return _keys;
  }

  bool get isOpen => !_disposed;
  bool get mediaOpen => !_disposed && _mediaRoot != null;

  SecureKey get mediaRoot {
    final root = _mediaRoot;
    if (_disposed || root == null) {
      throw const KeyUnavailable('Photos and videos are locked.');
    }
    return root;
  }

  void _openMedia(SecureKey root) {
    _mediaRoot?.dispose();
    _mediaRoot = root;
  }

  void closeMedia() {
    _mediaRoot?.dispose();
    _mediaRoot = null;
  }

  void dispose() {
    if (_disposed) return;
    closeMedia();
    _disposed = true;
    _keys.dispose();
  }
}

/// What the lock screen may know before anything is unlocked.
final class LockState {
  const LockState({
    required this.kind,
    required this.pinLength,
    required this.attemptsLeft,
    required this.biometrics,
    required this.logPublicKey,
  });

  final SecretKind kind;
  final int pinLength;
  final int attemptsLeft;
  final BiometricSlot? biometrics;
  final Uint8List logPublicKey;
}

/// Owns the vault's files and every key that opens them.
final class VaultService {
  VaultService({
    required this.root,
    required this.gate,
    required this.clock,
    required this.preferences,
    this.attempts = 8,
    this.attemptsBeforeWaiting = 4,
  }) : _pins = PinLocksmith(
         gate: gate,
         scope: 'vaultx.pin',
         attempts: attempts,
       ),
       _mediaPins = PinLocksmith(
         gate: gate,
         scope: 'vaultx.media',
         attempts: attempts,
       );

  final Directory root;
  final AttemptGate gate;
  final SteadyClock clock;
  final Preferences preferences;
  final int attempts;

  /// Wrong attempts allowed before each further one costs a wait.
  final int attemptsBeforeWaiting;

  final PinLocksmith _pins;
  final PinLocksmith _mediaPins;

  File get keyringFile => File('${root.path}/keyring.json');
  File get documentFile => File('${root.path}/vault.vxe');
  Directory get mediaDirectory => Directory('${root.path}/media');

  static SodiumSumo get _sodium => SodiumContext.instance.sodium;

  Future<bool> exists() => keyringFile.exists();

  /// 128-bit random identifier.
  static String newId() => _sodium.bin2hex(_sodium.randombytes.buf(16));

  // ------------------------------------------------------------------ create

  Future<VaultSession> create({
    required Uint8List secret,
    required SecretKind kind,
    required RecoveryCode recovery,
    required KdfProfile profile,
    VaultDocument? document,
  }) async {
    await SodiumContext.ensureInitialised();
    if (await exists()) throw StateError('A vault already exists.');
    await root.create(recursive: true);

    final keys = KeyHierarchy(KeyHierarchy.generateMasterKey());
    final session = VaultSession(keys);
    try {
      final pin = await _pins.create(
        secret: secret,
        kind: kind,
        protect: keys.masterKey,
        profile: profile,
      );
      final log = keys.deriveLogKeyPair();
      final logPublicKey = log.publicKey;
      log.dispose();
      final content = document ?? VaultDocument();
      _createMediaKey(session, content);
      // The document goes first: a keyring without one would look like a
      // vault whose contents had vanished.
      await saveDocument(session, content);
      await _writeKeyring(
        VaultKeyring(
          pin: pin,
          recovery: VaultKeyring.sealForRecovery(keys.masterKey, recovery),
          logPublicKey: logPublicKey,
        ),
      );
      await _pins.sweep(pin);
      await preferences.setCooldown(null);
      return session;
    } catch (_) {
      session.dispose();
      rethrow;
    }
  }

  // ------------------------------------------------------------------ unlock

  Future<LockState> lockState() async {
    final keyring = await _readKeyring();
    return LockState(
      kind: keyring.pin.kind,
      pinLength: keyring.pin.length,
      attemptsLeft: keyring.pin.attemptsLeft,
      biometrics: keyring.biometric,
      logPublicKey: keyring.logPublicKey,
    );
  }

  /// Unlocks with the PIN or passphrase.
  ///
  /// Throws [WrongSecret], [CoolingDown], [AttemptsExhausted],
  /// [AttemptKeysLost] or [VaultErased]. On success the used attempt is replaced before returning.
  Future<VaultSession> unlock(Uint8List secret) async {
    await SodiumContext.ensureInitialised();
    final wait = await remainingWait();
    if (wait > Duration.zero) throw CoolingDown(wait);

    final keyring = await _readKeyring();
    final PinLockOpened opened;
    try {
      opened = await _pins.open(
        lock: keyring.pin,
        secret: secret,
        persist: (lock) => _writeKeyring(keyring.copyWith(pin: lock)),
      );
    } on WrongSecret catch (e) {
      await _armWait(attempts - e.attemptsLeft);
      rethrow;
    } on AttemptsExhausted {
      if (preferences.eraseWhenExhausted) {
        await destroy();
        throw const VaultErased();
      }
      rethrow;
    }

    try {
      final refilled = await _pins.refill(
        lock: opened.lock,
        stretched: opened.stretched,
        protect: opened.key,
      );
      await _writeKeyring(keyring.copyWith(pin: refilled));
      await _pins.sweep(refilled);
    } on AttemptGateUnavailable {
      // The vault is open; the lock simply has one attempt fewer until the
      // keystore recovers and the next unlock tops it up.
    } finally {
      opened.stretched.dispose();
    }
    await preferences.setCooldown(null);
    return VaultSession(KeyHierarchy(opened.key));
  }

  /// Unlocks with a device key the keystore released to a live biometric.
  Future<VaultSession> unlockWithDeviceKey(SecureKey deviceKey) async {
    await SodiumContext.ensureInitialised();
    final keyring = await _readKeyring();
    return VaultSession(keyring.openWithDeviceKey(deviceKey));
  }

  /// Unlocks with the recovery key. Set a new PIN right after.
  Future<VaultSession> unlockWithRecovery(RecoveryCode code) async {
    await SodiumContext.ensureInitialised();
    final keyring = await _readKeyring();
    return VaultSession(keyring.openWithRecovery(code));
  }

  // ------------------------------------------------------------- credentials

  /// Replaces the PIN. Old attempt keys are destroyed, so a saved copy of the
  /// previous keyring cannot bring the old PIN back.
  Future<void> changeSecret({
    required VaultSession session,
    required Uint8List secret,
    required SecretKind kind,
    required KdfProfile profile,
  }) async {
    final pin = await _pins.create(
      secret: secret,
      kind: kind,
      protect: session.keys.masterKey,
      profile: profile,
    );
    await _writeKeyring((await _readKeyring()).copyWith(pin: pin));
    await _pins.sweep(pin);
    await preferences.setCooldown(null);
  }

  /// Replaces the recovery key. Media must be open, because its key has to be
  /// sealed to the new code as well.
  Future<void> changeRecovery({
    required VaultSession session,
    required VaultDocument document,
    required RecoveryCode code,
  }) async {
    if (mediaHasPin(document)) {
      document.mediaKey = {
        ...document.mediaKey!,
        'recovery': base64.encode(
          VaultKeyring.sealForRecovery(session.mediaRoot, code),
        ),
      };
      await saveDocument(session, document);
    }
    final keyring = await _readKeyring();
    await _writeKeyring(
      keyring.copyWith(
        recovery: VaultKeyring.sealForRecovery(session.keys.masterKey, code),
      ),
    );
  }

  Future<void> addBiometrics({
    required VaultSession session,
    required SecureKey deviceKey,
    required Uint8List wrapped,
    required Uint8List iv,
  }) async {
    final keyring = await _readKeyring();
    final slot = BiometricSlot(
      wrapped: wrapped,
      iv: iv,
      sealed: VaultKeyring.sealForDevice(session.keys.masterKey, deviceKey),
    );
    await _writeKeyring(keyring.copyWith(biometric: () => slot));
  }

  Future<void> removeBiometrics() async {
    final keyring = await _readKeyring();
    await _writeKeyring(keyring.copyWith(biometric: () => null));
  }

  // ------------------------------------------------------------------- media

  /// Gives media its own root key, wrapped by the vault until a PIN is set.
  void _createMediaKey(VaultSession session, VaultDocument document) {
    if (document.mediaKey != null) return;
    final mediaRoot = _sodium.secureRandom(32);
    document.mediaKey = _wrapMediaRoot(session, mediaRoot);
    session._openMedia(mediaRoot);
  }

  Map<String, Object?> _wrapMediaRoot(VaultSession session, SecureKey root) {
    final wrapping = session.keys.deriveMediaWrapKey();
    try {
      return {
        'sealed': base64.encode(
          root.runUnlockedSync(
            (bytes) =>
                SecureEnvelope.sealWithKey(key: wrapping, plaintext: bytes),
          ),
        ),
      };
    } finally {
      wrapping.dispose();
    }
  }

  bool mediaHasPin(VaultDocument document) =>
      document.mediaKey?.containsKey('lock') ?? false;

  PinLock mediaLock(VaultDocument document) =>
      PinLock.fromJson(document.mediaKey?['lock']);

  /// Opens media when no separate PIN protects it. Does nothing otherwise.
  void openMediaIfUnlocked(VaultSession session, VaultDocument document) {
    if (mediaHasPin(document)) return;
    final sealed = document.mediaKey?['sealed'];
    if (sealed is! String) {
      _createMediaKey(session, document);
      return;
    }
    final wrapping = session.keys.deriveMediaWrapKey();
    try {
      session._openMedia(_openRoot(wrapping, base64.decode(sealed)));
    } finally {
      wrapping.dispose();
    }
  }

  /// Opens media with its own PIN. Same rules as [unlock], except that running
  /// out of attempts leaves the recovery key as the way back in.
  Future<void> openMediaWithPin({
    required VaultSession session,
    required VaultDocument document,
    required Uint8List secret,
  }) async {
    Future<void> store(PinLock lock) async {
      document.mediaKey = {...document.mediaKey!, 'lock': lock.toJson()};
      await saveDocument(session, document);
    }

    final opened = await _mediaPins.open(
      lock: mediaLock(document),
      secret: secret,
      persist: store,
    );
    try {
      final refilled = await _mediaPins.refill(
        lock: opened.lock,
        stretched: opened.stretched,
        protect: opened.key,
      );
      await store(refilled);
      await _mediaPins.sweep(refilled);
    } on AttemptGateUnavailable {
      // As in [unlock]: open now, topped up next time.
    } finally {
      opened.stretched.dispose();
    }
    session._openMedia(opened.key);
  }

  void openMediaWithRecovery({
    required VaultSession session,
    required VaultDocument document,
    required RecoveryCode code,
  }) {
    final sealed = document.mediaKey?['recovery'];
    if (sealed is! String) throw const KeyUnavailable();
    final pair = code.keyPair();
    Uint8List? bytes;
    try {
      bytes = _sodium.crypto.box.sealOpen(
        cipherText: base64.decode(sealed),
        publicKey: pair.publicKey,
        secretKey: pair.secretKey,
      );
      session._openMedia(SecureKey.fromList(_sodium, bytes));
    } on SodiumException {
      throw const AuthenticationFailure();
    } finally {
      pair.dispose();
      bytes?.fillRange(0, bytes.length, 0);
    }
  }

  /// Puts media behind its own PIN. Files keep their keys; only the wrapping
  /// of the root key changes. [code] keeps recovery possible.
  Future<void> setMediaPin({
    required VaultSession session,
    required VaultDocument document,
    required Uint8List secret,
    required RecoveryCode code,
    required KdfProfile profile,
  }) async {
    // Prove the code is the real one before depending on it.
    (await _readKeyring()).openWithRecovery(code).dispose();
    final lock = await _mediaPins.create(
      secret: secret,
      kind: SecretKind.pin,
      protect: session.mediaRoot,
      profile: profile,
    );
    document.mediaKey = {
      'lock': lock.toJson(),
      'recovery': base64.encode(
        VaultKeyring.sealForRecovery(session.mediaRoot, code),
      ),
    };
    await saveDocument(session, document);
    await _mediaPins.sweep(lock);
  }

  Future<void> removeMediaPin({
    required VaultSession session,
    required VaultDocument document,
  }) async {
    document.mediaKey = _wrapMediaRoot(session, session.mediaRoot);
    await saveDocument(session, document);
    await _mediaPins.sweep(null);
  }

  File _mediaFile(String id) => File('${mediaDirectory.path}/$id.vxm');

  Future<int> storeMedia(
    VaultSession session,
    String id,
    Stream<List<int>> source,
  ) async {
    await mediaDirectory.create(recursive: true);
    final key = KeyHierarchy.deriveNamed(session.mediaRoot, id);
    try {
      return await MediaCipher.encrypt(
        source: source,
        destination: _mediaFile(id),
        fileKey: key,
      );
    } finally {
      key.dispose();
    }
  }

  Future<MediaReader> readMedia(VaultSession session, String id) async {
    final key = KeyHierarchy.deriveNamed(session.mediaRoot, id);
    try {
      return await MediaReader.open(file: _mediaFile(id), fileKey: key);
    } finally {
      key.dispose();
    }
  }

  Future<Uint8List> loadMedia(VaultSession session, String id) async {
    final reader = await readMedia(session, id);
    try {
      return await reader.read(0, reader.length);
    } finally {
      await reader.close();
    }
  }

  Future<void> deleteMedia(MediaItem item) async {
    await Shredder.shredFile(_mediaFile(item.id));
    await Shredder.shredFile(_mediaFile(item.thumbnailId));
  }

  /// Removes files no item refers to, left by an import that was interrupted
  /// between writing the file and saving the document.
  Future<void> sweepMedia(VaultDocument document) async {
    if (!await mediaDirectory.exists()) return;
    final known = {
      for (final item in document.media) ...[
        '${item.id}.vxm',
        '${item.thumbnailId}.vxm',
      ],
    };
    await for (final file in mediaDirectory.list()) {
      if (file is File && !known.contains(file.uri.pathSegments.last)) {
        await Shredder.shredFile(file);
      }
    }
  }

  // ---------------------------------------------------------------- document

  Future<VaultDocument> loadDocument(VaultSession session) async {
    if (!await documentFile.exists()) {
      throw const MalformedEnvelope('The vault file is missing.');
    }
    final key = session.keys.deriveVaultDataKey();
    Uint8List? plaintext;
    try {
      plaintext = SecureEnvelope.openWithKey(
        key: key,
        envelope: await documentFile.readAsBytes(),
      );
      final decoded = json.decode(utf8.decode(plaintext));
      if (decoded is! Map) {
        throw const MalformedEnvelope('The vault file is damaged.');
      }
      return VaultDocument.fromJson(Map<String, Object?>.from(decoded));
    } finally {
      plaintext?.fillRange(0, plaintext.length, 0);
      key.dispose();
    }
  }

  /// Written to a side file and renamed, so a crash or a full disk cannot
  /// leave a half-written vault.
  Future<void> saveDocument(
    VaultSession session,
    VaultDocument document,
  ) async {
    final key = session.keys.deriveVaultDataKey();
    final plaintext = Uint8List.fromList(encodeJson(document.toJson()));
    try {
      await _replace(
        documentFile,
        SecureEnvelope.sealWithKey(key: key, plaintext: plaintext),
      );
    } finally {
      plaintext.fillRange(0, plaintext.length, 0);
      key.dispose();
    }
  }

  // -------------------------------------------------------------------- wait

  /// Time left before the next PIN attempt.
  ///
  /// Measured in time since boot, so changing the phone's clock does nothing.
  /// A reboot starts the wait over rather than ending it.
  Future<Duration> remainingWait() async {
    final cooldown = preferences.cooldown;
    if (cooldown == null) return Duration.zero;
    final now = await clock.now();
    if (now.boot != cooldown.boot) {
      await preferences.setCooldown((
        boot: now.boot,
        untilMs: now.elapsedMs + cooldown.waitMs,
        waitMs: cooldown.waitMs,
      ));
      return Duration(milliseconds: cooldown.waitMs);
    }
    final left = cooldown.untilMs - now.elapsedMs;
    return left > 0 ? Duration(milliseconds: left) : Duration.zero;
  }

  Future<void> _armWait(int failures) async {
    if (failures < attemptsBeforeWaiting) return;
    final waitMs = 30000 * (1 << (failures - attemptsBeforeWaiting));
    final now = await clock.now();
    await preferences.setCooldown((
      boot: now.boot,
      untilMs: now.elapsedMs + waitMs,
      waitMs: waitMs,
    ));
  }

  // ------------------------------------------------------------------- erase

  /// Destroys the vault.
  ///
  /// Keys go first. Once the attempt keys and the keyring are gone, everything
  /// left on disk is ciphertext with no key, so a wipe cut short still leaves
  /// nothing recoverable.
  Future<void> destroy() async {
    await SodiumContext.ensureInitialised();
    await _pins.sweep(null);
    await _mediaPins.sweep(null);
    await Shredder.shredFile(keyringFile);
    await Shredder.shredFile(documentFile);
    await Shredder.shredDirectory(root);
    await preferences.clear();
  }

  // --------------------------------------------------------------- internals

  static SecureKey _openRoot(SecureKey wrapping, Uint8List envelope) {
    final bytes = SecureEnvelope.openWithKey(key: wrapping, envelope: envelope);
    try {
      return SecureKey.fromList(_sodium, bytes);
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  }

  Future<VaultKeyring> _readKeyring() async {
    if (!await keyringFile.exists()) {
      throw const KeyUnavailable('No vault has been created on this phone.');
    }
    return VaultKeyring.decode(await keyringFile.readAsBytes());
  }

  Future<void> _writeKeyring(VaultKeyring keyring) =>
      _replace(keyringFile, keyring.encode());

  static Future<void> _replace(File target, List<int> bytes) async {
    final temp = File('${target.path}.tmp');
    await temp.writeAsBytes(bytes, flush: true);
    await temp.rename(target.path);
  }
}
