import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart' hide LockState;

import '../crypto/attempt_gate.dart';
import '../crypto/crypto_errors.dart';
import '../crypto/kdf_profile.dart';
import '../crypto/media_cipher.dart';
import '../crypto/pin_lock.dart';
import '../crypto/recovery_code.dart';
import '../crypto/sodium_context.dart';
import '../models/vault_document.dart';
import '../platform/device.dart';
import '../services/access_log.dart';
import '../services/backup.dart';
import '../services/checkup.dart';
import '../services/entry_secrets.dart';
import '../services/leak_check.dart';
import '../services/legacy_vault.dart';
import '../services/preferences.dart';
import '../services/vault_service.dart';

enum Phase {
  starting,

  /// No vault yet.
  setup,

  /// A vault from VaultX 3 is waiting for its old PIN.
  legacy,
  locked,

  /// The PIN can no longer open the vault. Only the recovery key can.
  recovery,

  /// The recovery key was right; a new PIN has to be chosen.
  newSecret,

  /// Strict mode found a hazard.
  refused,
  open,

  /// The vault's files cannot be read.
  broken,
}

enum UnlockResult {
  opened,
  wrong,
  waiting,

  /// Biometrics matched, but the PIN is due.
  pinDue,

  /// The PIN has stopped working; see [Phase.recovery].
  exhausted,
  erased,
  cancelled,
  biometricsLockedOut,
  biometricsChanged,
  unavailable,

  /// Something broke that should not have.
  failed,
}

/// Drives the vault for the interface: what is open, and when it locks.
class VaultController extends ChangeNotifier with WidgetsBindingObserver {
  VaultController({required this.device, this.fixedProfile});

  final Device device;

  /// Skips measuring the phone. For tests.
  final KdfProfile? fixedProfile;

  static const Duration idleLimit = Duration(minutes: 3);
  static const Duration pickerLimit = Duration(minutes: 5);
  static const Duration clipboardTime = Duration(seconds: 30);

  /// Biometrics alone are not enough after this long, so the PIN is not
  /// forgotten and a coerced finger does not open the vault forever.
  static const Duration pinEvery = Duration(days: 7);

  late Preferences preferences;
  late VaultService service;
  late AccessLog log;
  late LegacyVault legacy;
  late File _movingMarker;

  Phase _phase = Phase.starting;
  Phase get phase => _phase;

  LockState? lockState;
  Set<Hazard> hazards = const {};
  GateStrength gateStrength = GateStrength.app;
  bool biometricsReady = false;

  /// True right after the vault erased itself, for the message on setup.
  bool erasedItself = false;

  bool _working = false;
  bool get working => _working;

  VaultSession? _session;
  VaultDocument? _document;
  Map<String, Object?>? _legacyContent;
  BackupContent? _restoring;

  bool get isUpgrade => _legacyContent != null;
  int? get restoringCount => _restoring?.entries.length;

  /// Counts unlocks, so the interface starts afresh each time.
  int visit = 0;

  VaultSession get _open => _session ?? (throw const KeyUnavailable());
  VaultDocument get document => _document ?? (throw const KeyUnavailable());

  // ------------------------------------------------------------------- start

  Future<void> start() async {
    WidgetsBinding.instance.addObserver(this);
    final paths = await device.paths();
    final root = Directory(paths.vault);
    legacy = LegacyVault(Directory(paths.legacy));
    log = AccessLog(Directory('${root.path}/log'));
    _movingMarker = File('${root.path}/moving');
    preferences = await Preferences.load(root);
    service = VaultService(
      root: root,
      gate: device,
      clock: device,
      preferences: preferences,
    );
    device
      ..onMediaRead = _readRange
      ..onScreenOff = lock;
    await Future.wait([
      SodiumContext.ensureInitialised(),
      device.hazards().then((found) => hazards = found),
      device.strength().then((strength) => gateStrength = strength),
      device.biometricsReady().then((ready) => biometricsReady = ready),
    ]);
    await _settle();
  }

  /// Works out where to begin, from what is on disk.
  Future<void> _settle() async {
    if (preferences.refuseHazards && hazards.isNotEmpty) {
      return _go(Phase.refused);
    }
    if (await _movingMarker.exists()) {
      if (await service.exists() && await legacy.exists()) {
        // Moving from VaultX 3 was cut short. The old vault is only erased
        // once everything has been copied, so starting over loses nothing.
        await service.destroy();
      } else {
        await legacy.erase();
        await _movingMarker.delete();
      }
    }
    if (!await service.exists()) {
      return _go(await legacy.exists() ? Phase.legacy : Phase.setup);
    }
    try {
      await _refreshLock();
      _go(lockState!.attemptsLeft == 0 ? Phase.recovery : Phase.locked);
    } on CryptoFailure {
      _go(Phase.broken);
    }
  }

  void _go(Phase phase) {
    _phase = phase;
    notifyListeners();
  }

  Future<void> _refreshLock() async {
    lockState = await service.lockState();
    _setWait(await service.remainingWait());
  }

  // -------------------------------------------------------------------- wait

  Duration _wait = Duration.zero;
  final Stopwatch _sinceWait = Stopwatch();

  /// Time until the next PIN may be tried. For display; the service checks
  /// again against the time since boot.
  Duration get waitLeft {
    final left = _wait - _sinceWait.elapsed;
    return left.isNegative ? Duration.zero : left;
  }

  void _setWait(Duration wait) {
    _wait = wait;
    _sinceWait
      ..reset()
      ..start();
  }

  // ------------------------------------------------------------------ unlock

  Future<UnlockResult> unlock(String secret) => _attempt(() async {
    final session = await _withBytes(secret, service.unlock);
    await _enter(session, AccessKind.openedWithPin);
    return UnlockResult.opened;
  });

  Future<UnlockResult> unlockWithBiometrics() => _attempt(() async {
    final slot = lockState?.biometrics;
    if (slot == null) return UnlockResult.unavailable;
    final key = await device.unlockBiometrics(slot.wrapped, slot.iv);
    final VaultSession session;
    try {
      session = await service.unlockWithDeviceKey(key);
    } finally {
      key.dispose();
    }
    final entered = await _enter(session, AccessKind.openedWithBiometrics);
    return entered ? UnlockResult.opened : UnlockResult.pinDue;
  });

  Future<UnlockResult> _attempt(Future<UnlockResult> Function() open) async {
    if (_working) return UnlockResult.cancelled;
    _working = true;
    notifyListeners();
    try {
      return await open();
    } on WrongSecret catch (e) {
      await _refreshLock();
      unawaited(_recordWrongPin(service.attempts - e.attemptsLeft));
      return UnlockResult.wrong;
    } on CoolingDown catch (e) {
      _setWait(e.remaining);
      return UnlockResult.waiting;
    } on AttemptsExhausted {
      await _refreshLock();
      unawaited(_recordWrongPin(service.attempts));
      _phase = Phase.recovery;
      return UnlockResult.exhausted;
    } on AttemptKeysLost {
      _phase = Phase.recovery;
      return UnlockResult.exhausted;
    } on VaultErased {
      await _forgetAfterErase(itself: true);
      return UnlockResult.erased;
    } on BiometricChanged {
      await service.removeBiometrics();
      await device.forgetBiometrics();
      await _refreshLock();
      return UnlockResult.biometricsChanged;
    } on BiometricCancelled {
      return UnlockResult.cancelled;
    } on BiometricLockedOut {
      return UnlockResult.biometricsLockedOut;
    } on BiometricUnavailable {
      return UnlockResult.unavailable;
    } on AttemptGateUnavailable {
      return UnlockResult.unavailable;
    } on CryptoFailure {
      _phase = Phase.broken;
      return UnlockResult.unavailable;
    } catch (error, stack) {
      // A bug, but the keypad must stay usable. The try it cost is gone.
      FlutterError.reportError(
        FlutterErrorDetails(exception: error, stack: stack, library: 'VaultX'),
      );
      await _refreshLock();
      return UnlockResult.failed;
    } finally {
      _working = false;
      notifyListeners();
    }
  }

  /// Loads the document and shows it. False if the PIN is due instead.
  Future<bool> _enter(VaultSession session, AccessKind kind) async {
    final now = DateTime.now();
    try {
      final loaded = await service.loadDocument(session);
      final last = loaded.lastPinUnlock;
      if (kind == AccessKind.openedWithBiometrics &&
          (last == null || now.difference(last).abs() > pinEvery)) {
        session.dispose();
        return false;
      }
      service.openMediaIfUnlocked(session, loaded);
      if (kind == AccessKind.openedWithPin) {
        loaded.lastPinUnlock = now;
        await _tolerateFullDisk(() => service.saveDocument(session, loaded));
      }
      _session = session;
      _document = loaded;
    } catch (_) {
      session.dispose();
      rethrow;
    }
    // The tries were topped up on the way in.
    await _refreshLock();
    await _tolerateFullDisk(
      () => log.add(kind, publicKey: lockState!.logPublicKey),
    );
    _reveal();
    return true;
  }

  void _reveal() {
    _phase = Phase.open;
    visit++;
    erasedItself = false;
    _reopenDraft();
    _watchIdle();
    unawaited(service.sweepMedia(document));
    notifyListeners();
  }

  /// A full disk must not keep anyone out of their own vault.
  static Future<void> _tolerateFullDisk(Future<void> Function() write) async {
    try {
      await write();
    } on FileSystemException {
      // Nothing is lost: both are written again at the next unlock.
    }
  }

  Future<void> _recordWrongPin(int failures) async {
    final publicKey = lockState?.logPublicKey;
    if (publicKey == null) return;
    final photograph = preferences.photographIntruders && failures >= 3;
    final photo = photograph ? await device.takePhoto() : null;
    await _tolerateFullDisk(
      () => log.add(AccessKind.wrongPin, publicKey: publicKey, photo: photo),
    );
  }

  /// Opens the vault with the recovery key; a new PIN must follow.
  Future<void> recover(String input) async {
    final code = RecoveryCode.parse(input);
    try {
      final session = await service.unlockWithRecovery(code);
      try {
        final loaded = await service.loadDocument(session);
        service.openMediaIfUnlocked(session, loaded);
        if (service.mediaHasPin(loaded)) {
          service.openMediaWithRecovery(
            session: session,
            document: loaded,
            code: code,
          );
        }
        _document = loaded;
      } catch (_) {
        session.dispose();
        rethrow;
      }
      _session = session;
      await log.add(
        AccessKind.openedWithRecovery,
        publicKey: lockState!.logPublicKey,
      );
      _go(Phase.newSecret);
    } finally {
      code.dispose();
    }
  }

  Future<void> finishRecovery(String secret, SecretKind kind) async {
    await _replaceSecret(secret, kind);
    document.lastPinUnlock = DateTime.now();
    await service.saveDocument(_open, document);
    _reveal();
  }

  // ------------------------------------------------------------------- setup

  /// Checks the PIN of a VaultX 3 vault and keeps its content for
  /// [createVault]. Throws [AuthenticationFailure] when wrong.
  Future<void> openLegacy(String pin) async {
    _legacyContent = await _withBytes(pin, legacy.open);
    _go(Phase.setup);
  }

  Future<void> openBackupForSetup(Uint8List file, String passphrase) async {
    _restoring = await _withBytes(
      passphrase,
      (bytes) => Backup.open(file: file, passphrase: bytes),
    );
    notifyListeners();
  }

  /// Creates the vault and fills it from an old vault or a backup.
  /// The interface shows it after [finishSetup].
  Future<LegacyReport?> createVault({
    required String secret,
    required SecretKind kind,
    required RecoveryCode recovery,
  }) async {
    final moving = _legacyContent;
    if (moving != null) await _movingMarker.create(recursive: true);
    final content = VaultDocument(lastPinUnlock: DateTime.now());
    final profile = await _profile();
    final session = await _withBytes(
      secret,
      (bytes) => service.create(
        secret: bytes,
        kind: kind,
        recovery: recovery,
        profile: profile,
        document: content,
      ),
    );
    LegacyReport? report;
    try {
      await _refreshLock();
      if (_restoring case final backup?) {
        Backup.merge(keys: session.keys, document: content, content: backup);
        await service.saveDocument(session, content);
      }
      if (moving != null) {
        report = await legacy.moveInto(
          content: moving,
          service: service,
          session: session,
          document: content,
          log: log,
          logPublicKey: lockState!.logPublicKey,
        );
        await service.saveDocument(session, content);
        await legacy.erase();
        await device.purgeLegacySecrets();
        await _movingMarker.delete();
      }
    } catch (_) {
      // Leave no half-filled vault behind; the source is still complete.
      session.dispose();
      await service.destroy();
      rethrow;
    }
    _legacyContent = null;
    _restoring = null;
    _session = session;
    _document = content;
    return report;
  }

  void finishSetup() => _reveal();

  Future<KdfProfile> _profile() async {
    if (fixedProfile case final profile?) return profile;
    final hardware = await device.hardware();
    return KdfProfile.calibrate(
      SodiumContext.instance.sodium,
      totalMemory: hardware.totalMemory,
    );
  }

  // -------------------------------------------------------------------- lock

  void lock() {
    if (_session == null) return;
    _holdDraft();
    _idle?.cancel();
    _awayTimer?.cancel();
    _leftAt = null;
    veiled = false;
    for (final token in _players.keys.toList()) {
      unawaited(closeVideo(token));
    }
    _thumbnails.clear();
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    _session!.dispose();
    _session = null;
    _document = null;
    _checkup = null;
    _go(lockState?.attemptsLeft == 0 ? Phase.recovery : Phase.locked);
  }

  Timer? _idle;
  final Stopwatch _sinceTouch = Stopwatch();
  int _busy = 0;
  int _outside = 0;

  /// Any sign of use: a touch, typing, a video playing.
  void touched() => _sinceTouch.reset();

  void _watchIdle() {
    _sinceTouch
      ..reset()
      ..start();
    _idle?.cancel();
    _idle = Timer.periodic(const Duration(seconds: 10), (_) {
      if (_busy == 0 && _sinceTouch.elapsed > idleLimit) lock();
    });
  }

  /// Covers the content while it is not yet known whether to lock.
  bool veiled = false;
  Future<({int boot, int elapsedMs})>? _leftAt;
  Timer? _awayTimer;

  Duration get _graceAway =>
      _outside > 0 ? pickerLimit : Duration(seconds: document.lockAfterSeconds);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_session == null) return;
    switch (state) {
      case AppLifecycleState.hidden || AppLifecycleState.paused:
        if (_leftAt != null) return;
        if (_graceAway == Duration.zero && _busy == 0) return lock();
        // Time since boot, sleep included. A timer alone would stand still
        // while the phone sleeps.
        _leftAt = device.now();
        veiled = true;
        notifyListeners();
        _awayTimer = Timer(_graceAway, _lockWhenIdle);
      case AppLifecycleState.resumed:
        unawaited(_return());
      case AppLifecycleState.inactive || AppLifecycleState.detached:
        break;
    }
  }

  Future<void> _return() async {
    final leftAt = _leftAt;
    if (leftAt == null) return;
    _awayTimer?.cancel();
    final grace = _graceAway;
    final left = await leftAt, now = await device.now();
    if (_session == null) return;
    _leftAt = null;
    veiled = false;
    final away = Duration(milliseconds: now.elapsedMs - left.elapsedMs);
    if (away >= grace && _busy == 0) return lock();
    touched();
    notifyListeners();
  }

  void _lockWhenIdle() {
    if (_busy == 0) return lock();
    _awayTimer = Timer(const Duration(seconds: 2), _lockWhenIdle);
  }

  /// Runs [work] without locking in the middle of it.
  Future<T> _busyWith<T>(Future<T> Function() work) async {
    _busy++;
    try {
      return await work();
    } finally {
      _busy--;
      touched();
    }
  }

  /// Runs something that opens a system screen on top of the app, such as the
  /// photo picker, which would otherwise look like leaving.
  Future<T> outside<T>(Future<T> Function() visit) async {
    _outside++;
    try {
      return await visit();
    } finally {
      // The app returns to the front a moment after the answer arrives.
      Timer(const Duration(seconds: 1), () => _outside--);
    }
  }

  // ------------------------------------------------------------------ drafts

  Map<String, Object?> Function()? _draftSource;
  Uint8List? _heldDraft;

  /// A half-written entry that was open when the vault locked.
  Map<String, Object?>? reopenedDraft;

  /// Lets the editor hand over its content if the vault locks meanwhile.
  void watchDraft(Map<String, Object?> Function()? source) =>
      _draftSource = source;

  void _holdDraft() {
    final source = _draftSource, publicKey = lockState?.logPublicKey;
    _draftSource = null;
    if (source == null || publicKey == null) return;
    // Sealed to a key whose other half is inside the vault, so not even this
    // process can read it back before the next unlock.
    final bytes = Uint8List.fromList(encodeJson(source()));
    _heldDraft = SodiumContext.instance.sodium.crypto.box.seal(
      message: bytes,
      publicKey: publicKey,
    );
    bytes.fillRange(0, bytes.length, 0);
  }

  void _reopenDraft() {
    final sealed = _heldDraft;
    _heldDraft = null;
    if (sealed == null) return;
    final pair = _open.keys.deriveLogKeyPair();
    try {
      final bytes = SodiumContext.instance.sodium.crypto.box.sealOpen(
        cipherText: sealed,
        publicKey: pair.publicKey,
        secretKey: pair.secretKey,
      );
      reopenedDraft = json.decode(utf8.decode(bytes)) as Map<String, Object?>;
    } finally {
      pair.dispose();
    }
  }

  // ---------------------------------------------------------------- document

  Future<void>? _writing;

  /// Runs writes one after another.
  Future<T> _serial<T>(Future<T> Function() write) async {
    while (_writing != null) {
      await _writing;
    }
    final done = Completer<void>();
    _writing = done.future;
    try {
      return await write();
    } finally {
      _writing = null;
      done.complete();
    }
  }

  Checkup? _checkup;
  Checkup get checkup => _checkup ??= Checkup.of(document.entries);

  /// Changes the document and saves it. If saving fails, the change is undone
  /// so that the screen never shows something that is not on disk.
  Future<T> _change<T>(T Function(VaultDocument document) edit) =>
      _serial(() async {
        final session = _open, current = document;
        final result = edit(current);
        try {
          await service.saveDocument(session, current);
        } on FileSystemException {
          if (session.isOpen) _document = await service.loadDocument(session);
          rethrow;
        } finally {
          _checkup = null;
          if (session.isOpen) notifyListeners();
        }
        return result;
      });

  Entry? entry(String id) {
    for (final entry in document.entries) {
      if (entry.id == id) return entry;
    }
    return null;
  }

  String password(Entry entry) => EntrySecrets.password(_open.keys, entry);
  String notes(Entry entry) => EntrySecrets.notes(_open.keys, entry);

  Future<String> saveEntry(EntryDraft draft, {String? id}) => _change((doc) {
    final at = doc.entries.indexWhere((entry) => entry.id == id);
    final sealed = EntrySecrets.seal(
      _open.keys,
      id: id ?? VaultService.newId(),
      draft: draft,
      previous: at < 0 ? null : doc.entries[at],
    );
    if (at < 0) {
      doc.entries.add(sealed);
    } else {
      doc.entries[at] = sealed;
    }
    return sealed.id;
  });

  Future<void> deleteEntry(String id) =>
      _change((doc) => doc.entries.removeWhere((entry) => entry.id == id));

  /// Puts back an entry that was just deleted.
  Future<void> restoreEntry(Entry entry) =>
      _change((doc) => doc.entries.add(entry));

  Future<String> addFolder(String name) => _change((doc) {
    final folder = Folder(id: VaultService.newId(), name: name.trim());
    doc.folders.add(folder);
    return folder.id;
  });

  Future<void> renameFolder(String id, String name) => _change((doc) {
    final at = doc.folders.indexWhere((folder) => folder.id == id);
    if (at >= 0) doc.folders[at] = Folder(id: id, name: name.trim());
  });

  /// Removes a folder. Its entries stay, outside any folder.
  Future<void> deleteFolder(String id) => _change((doc) {
    doc.folders.removeWhere((folder) => folder.id == id);
    for (final (at, entry) in doc.entries.indexed.toList()) {
      if (entry.folderId == id) doc.entries[at] = entry.inFolder(null);
    }
  });

  Future<void> copy(String secret) => device.copySecret(secret, clipboardTime);

  Future<void> setLockAfter(int seconds) =>
      _change((doc) => doc.lockAfterSeconds = seconds);

  // ------------------------------------------------------------------- leaks

  Future<void> allowLeakChecks(bool allowed) =>
      _change((doc) => doc.leakChecksAllowed = allowed);

  /// Looks every password up. Throws [LeakCheckFailed] if any lookup failed;
  /// what was found up to then is kept.
  Future<void> checkLeaks(void Function(int done, int total) progress) =>
      _busyWith(() async {
        if (!document.leakChecksAllowed) return;
        final check = LeakCheck();
        final pending = checkup.checked;
        final found = <String, int>{};
        try {
          for (final (index, entry) in pending.indexed) {
            progress(index, pending.length);
            final bytes = EntrySecrets.passwordBytes(_open.keys, entry);
            try {
              found[entry.id] = await check.count(bytes);
            } finally {
              bytes.fillRange(0, bytes.length, 0);
            }
          }
        } finally {
          check.close();
          if (_session != null && found.isNotEmpty) {
            final at = DateTime.now();
            await _change((doc) {
              for (final (index, entry) in doc.entries.indexed.toList()) {
                final count = found[entry.id];
                if (count != null) {
                  doc.entries[index] = entry.withLeaks(count, at);
                }
              }
            });
          }
        }
      });

  // ------------------------------------------------------------------- media

  bool get mediaHasPin => service.mediaHasPin(document);
  bool get mediaOpen => _session?.mediaOpen ?? false;
  int get mediaAttemptsLeft => service.mediaLock(document).attemptsLeft;
  int get mediaPinLength => service.mediaLock(document).length;

  Future<void> openMedia(String pin) async {
    try {
      await _serial(
        () => _withBytes(
          pin,
          (bytes) => service.openMediaWithPin(
            session: _open,
            document: document,
            secret: bytes,
          ),
        ),
      );
    } finally {
      notifyListeners();
    }
  }

  void openMediaWithRecovery(String input) {
    final code = RecoveryCode.parse(input);
    try {
      service.openMediaWithRecovery(
        session: _open,
        document: document,
        code: code,
      );
    } finally {
      code.dispose();
    }
    notifyListeners();
  }

  void lockMedia() {
    _thumbnails.clear();
    _open.closeMedia();
    notifyListeners();
  }

  Future<void> setMediaPin(String pin, String recovery) async {
    final code = RecoveryCode.parse(recovery);
    final profile = await _profile();
    try {
      await _serial(
        () => _withBytes(
          pin,
          (bytes) => service.setMediaPin(
            session: _open,
            document: document,
            secret: bytes,
            code: code,
            profile: profile,
          ),
        ),
      );
    } finally {
      code.dispose();
    }
    notifyListeners();
  }

  Future<void> removeMediaPin() async {
    await _serial(
      () => service.removeMediaPin(session: _open, document: document),
    );
    notifyListeners();
  }

  /// Asks for photos and videos and moves copies into the vault.
  /// Returns how many were added; null if nothing was picked.
  Future<int?> importMedia(void Function(int done, int total) progress) async {
    final picked = await outside(device.pickMedia);
    if (picked.isEmpty) return null;
    return _busyWith(() async {
      for (final (index, source) in picked.indexed) {
        progress(index, picked.length);
        final session = _open;
        final id = VaultService.newId();
        final size = await service.storeMedia(
          session,
          id,
          device.read(source.uri),
        );
        final thumbnail = source.thumbnail;
        final item = MediaItem(
          id: id,
          kind: source.isVideo ? MediaKind.video : MediaKind.photo,
          name: source.name,
          mimeType: source.mimeType,
          size: size,
          addedAt: DateTime.now(),
          hasThumbnail: thumbnail != null,
          durationMs: source.durationMs,
        );
        if (thumbnail != null) {
          await service.storeMedia(
            session,
            item.thumbnailId,
            Stream.value(thumbnail),
          );
        }
        await _change((doc) => doc.media.add(item));
      }
      return picked.length;
    });
  }

  Future<void> deleteMedia(Set<String> ids) async {
    final removed = [
      for (final item in document.media)
        if (ids.contains(item.id)) item,
    ];
    // The list first: a file without an item is swept up at the next unlock,
    // an item without a file would be a broken picture.
    await _change((doc) => doc.media.removeWhere(removed.contains));
    for (final item in removed) {
      _thumbnails.remove(item.id);
      await service.deleteMedia(item);
    }
  }

  final LinkedHashMap<String, Uint8List> _thumbnails = LinkedHashMap();
  static const int _heldThumbnails = 240;

  Uint8List? heldThumbnail(MediaItem item) => _thumbnails[item.id];

  Future<Uint8List> thumbnail(MediaItem item) async {
    final held = _thumbnails.remove(item.id);
    final bytes = held ?? await service.loadMedia(_open, item.thumbnailId);
    _thumbnails[item.id] = bytes;
    if (_thumbnails.length > _heldThumbnails) {
      _thumbnails.remove(_thumbnails.keys.first);
    }
    return bytes;
  }

  Future<Uint8List> photo(MediaItem item) => service.loadMedia(_open, item.id);

  /// Writes a decrypted copy to a place the user picks.
  Future<bool> exportMedia(MediaItem item) async {
    final reader = await service.readMedia(_open, item.id);
    try {
      return await outside(
        () => _busyWith(
          () => device.saveAs(
            name: item.name.isEmpty ? _exportName(item) : item.name,
            mimeType: item.mimeType,
            content: _pieces(reader),
          ),
        ),
      );
    } finally {
      await reader.close();
    }
  }

  static String _exportName(MediaItem item) =>
      '${item.kind.name}-${item.addedAt.millisecondsSinceEpoch}.'
      '${item.mimeType.split('/').last}';

  static Stream<Uint8List> _pieces(MediaReader reader) async* {
    const step = MediaCipher.defaultChunkSize;
    for (var at = 0; at < reader.length; at += step) {
      yield await reader.read(at, math.min(step, reader.length - at));
    }
  }

  final Map<String, MediaReader> _players = {};

  /// Makes a video playable without ever writing it out in the clear: the
  /// player asks for ranges and [_readRange] decrypts just those.
  Future<({Uri uri, String token})> openVideo(MediaItem item) async {
    final reader = await service.readMedia(_open, item.id);
    final token = VaultService.newId();
    _players[token] = reader;
    try {
      final uri = await device.shareWithPlayer(
        token: token,
        length: reader.length,
        mimeType: item.mimeType,
      );
      return (uri: uri, token: token);
    } catch (_) {
      await closeVideo(token);
      rethrow;
    }
  }

  Future<void> closeVideo(String token) async {
    final reader = _players.remove(token);
    if (reader == null) return;
    await device.stopSharing(token);
    await reader.close();
  }

  Future<Uint8List> _readRange(String token, int offset, int count) async =>
      await _players[token]?.read(offset, count) ?? Uint8List(0);

  // ------------------------------------------------------------- credentials

  /// Asks for the PIN again before something sensitive. A wrong answer costs
  /// an attempt like any other.
  Future<UnlockResult> confirm(String secret) async {
    final result = await _attempt(() async {
      final session = await _withBytes(secret, service.unlock);
      session.dispose();
      await _refreshLock();
      return UnlockResult.opened;
    });
    if (result == UnlockResult.exhausted) {
      lock();
      _go(Phase.recovery);
    }
    return result;
  }

  Future<void> changeSecret(String secret, SecretKind kind) =>
      _replaceSecret(secret, kind);

  Future<void> _replaceSecret(String secret, SecretKind kind) async {
    final profile = await _profile();
    await _withBytes(
      secret,
      (bytes) => service.changeSecret(
        session: _open,
        secret: bytes,
        kind: kind,
        profile: profile,
      ),
    );
    await _refreshLock();
    notifyListeners();
  }

  /// Throws [AuthenticationFailure] if [input] is not this vault's key.
  Future<void> checkRecoveryKey(String input) async {
    final code = RecoveryCode.parse(input);
    try {
      (await service.unlockWithRecovery(code)).dispose();
    } finally {
      code.dispose();
    }
  }

  Future<void> changeRecovery(RecoveryCode code) => _serial(
    () =>
        service.changeRecovery(session: _open, document: document, code: code),
  );

  Future<void> enableBiometrics() async {
    final enrolled = await device.enrolBiometrics();
    try {
      await service.addBiometrics(
        session: _open,
        deviceKey: enrolled.key,
        wrapped: enrolled.wrapped,
        iv: enrolled.iv,
      );
    } finally {
      enrolled.key.dispose();
    }
    await _refreshLock();
    notifyListeners();
  }

  Future<void> disableBiometrics() async {
    await service.removeBiometrics();
    await device.forgetBiometrics();
    await _refreshLock();
    notifyListeners();
  }

  // ------------------------------------------------------------------ backup

  Future<bool> exportBackup(String passphrase) => _busyWith(() async {
    final file = await _withBytes(
      passphrase,
      (bytes) =>
          Backup.seal(keys: _open.keys, document: document, passphrase: bytes),
    );
    final now = DateTime.now();
    final saved = await outside(
      () => device.saveAs(
        name: Backup.fileName(now),
        mimeType: Backup.mimeType,
        content: Stream.value(file),
      ),
    );
    if (saved) await _change((doc) => doc.lastBackup = now);
    return saved;
  });

  Future<Uint8List?> pickBackup() => outside(device.openFile);

  Future<int> importBackup(Uint8List file, String passphrase) =>
      _busyWith(() async {
        final content = await _withBytes(
          passphrase,
          (bytes) => Backup.open(file: file, passphrase: bytes),
        );
        return _change(
          (doc) =>
              Backup.merge(keys: _open.keys, document: doc, content: content),
        );
      });

  // --------------------------------------------------------------------- log

  Future<List<AccessRecord>> accessRecords() => log.read(_open.keys);
  Future<void> clearAccessLog() => log.clear();

  // ------------------------------------------------------------- preferences

  Future<void> prefer(
    Future<void> Function(Preferences preferences) set,
  ) async {
    await set(preferences);
    notifyListeners();
  }

  /// Returns false if the camera permission was not given.
  Future<bool> setPhotographIntruders(bool value) async {
    if (value && !await outside(device.requestCamera)) return false;
    await prefer((p) => p.setPhotographIntruders(value));
    return true;
  }

  // ------------------------------------------------------------------- erase

  Future<void> eraseEverything() async {
    lock();
    _go(Phase.starting);
    await service.destroy();
    await legacy.erase();
    await _forgetAfterErase(itself: false);
    notifyListeners();
  }

  Future<void> _forgetAfterErase({required bool itself}) async {
    await device.forgetBiometrics();
    _session?.dispose();
    _session = null;
    _document = null;
    _heldDraft = null;
    _draftSource = null;
    lockState = null;
    erasedItself = itself;
    _phase = Phase.setup;
  }

  // --------------------------------------------------------------- internals

  static Future<T> _withBytes<T>(
    String secret,
    Future<T> Function(Uint8List bytes) use,
  ) async {
    final bytes = utf8.encode(secret);
    try {
      return await use(bytes);
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _idle?.cancel();
    _awayTimer?.cancel();
    _session?.dispose();
    super.dispose();
  }
}
