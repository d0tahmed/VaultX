import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:sodium/sodium_sumo.dart';

import '../crypto/key_hierarchy.dart';
import '../crypto/shredder.dart';
import '../crypto/sodium_context.dart';

enum AccessKind {
  openedWithPin,
  openedWithBiometrics,
  openedWithRecovery,
  wrongPin,
}

final class AccessRecord {
  const AccessRecord({
    required this.file,
    required this.kind,
    required this.at,
    this.photo,
  });

  final File file;
  final AccessKind kind;
  final DateTime at;
  final Uint8List? photo;
}

/// Who tried to open the vault, and when.
///
/// Records are written while the vault is locked, so they are sealed to a
/// public key whose secret half lives inside the vault. Someone holding the
/// phone can delete the files but cannot read them, photos included.
final class AccessLog {
  const AccessLog(this.directory);

  final Directory directory;
  static const int _keep = 100;

  static SodiumSumo get _sodium => SodiumContext.instance.sodium;

  Future<void> add(
    AccessKind kind, {
    required Uint8List publicKey,
    Uint8List? photo,
    DateTime? at,
  }) async {
    final time = at ?? DateTime.now();
    final message = Uint8List.fromList(
      utf8.encode(
        json.encode({
          'kind': kind.name,
          'at': time.millisecondsSinceEpoch,
          if (photo != null) 'photo': base64.encode(photo),
        }),
      ),
    );
    final sealed = _sodium.crypto.box.seal(
      message: message,
      publicKey: publicKey,
    );
    message.fillRange(0, message.length, 0);
    await directory.create(recursive: true);
    final stamp = time.millisecondsSinceEpoch.toString().padLeft(14, '0');
    final suffix = _sodium.bin2hex(_sodium.randombytes.buf(4));
    await File('${directory.path}/$stamp-$suffix.vxl')
        .writeAsBytes(sealed, flush: true);
    await _prune();
  }

  /// Newest first. Records that do not open are skipped.
  Future<List<AccessRecord>> read(KeyHierarchy keys) async {
    final pair = keys.deriveLogKeyPair();
    try {
      final records = <AccessRecord>[];
      for (final file in await _files()) {
        try {
          final bytes = _sodium.crypto.box.sealOpen(
            cipherText: await file.readAsBytes(),
            publicKey: pair.publicKey,
            secretKey: pair.secretKey,
          );
          final map = json.decode(utf8.decode(bytes)) as Map;
          final photo = map['photo'];
          records.add(
            AccessRecord(
              file: file,
              kind: AccessKind.values.byName(map['kind'] as String),
              at: DateTime.fromMillisecondsSinceEpoch(map['at'] as int),
              photo: photo is String ? base64.decode(photo) : null,
            ),
          );
        } on Exception {
          continue;
        }
      }
      return records;
    } finally {
      pair.dispose();
    }
  }

  Future<void> remove(AccessRecord record) => Shredder.shredFile(record.file);

  Future<void> clear() => Shredder.shredDirectory(directory);

  Future<List<File>> _files() async {
    if (!await directory.exists()) return const [];
    final files = await directory
        .list()
        .where((entity) => entity is File && entity.path.endsWith('.vxl'))
        .cast<File>()
        .toList();
    return files..sort((a, b) => b.path.compareTo(a.path));
  }

  Future<void> _prune() async {
    for (final file in (await _files()).skip(_keep)) {
      await Shredder.shredFile(file);
    }
  }
}
