import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:encrypt/encrypt.dart' as enc;

import '../crypto/crypto_errors.dart';
import '../crypto/shredder.dart';
import '../models/vault_document.dart';
import 'access_log.dart';
import 'entry_secrets.dart';
import 'vault_service.dart';

/// Counts of what moved, for the message shown afterwards.
final class LegacyReport {
  const LegacyReport({
    required this.entries,
    required this.media,
    required this.mediaMissing,
  });

  final int entries;
  final int media;

  /// Items the old vault listed whose files were already gone.
  final int mediaMissing;
}

/// Reads a vault written by VaultX 3 and earlier, exactly as it was written:
///
///  * the key is 100,000 rounds of plain SHA-256 over `salt || pin`;
///  * the content is AES-256-CBC with no authentication tag, so a wrong PIN
///    and a damaged file look the same;
///  * photos and videos were copied, never encrypted.
///
/// Nothing is ever written back in this format.
final class LegacyVault {
  const LegacyVault(this.root);

  final Directory root;
  static const int _iterations = 100000;

  File get _document => File('${root.path}/vaultx_core.enc');
  File get _salt => File('${root.path}/vaultx_install.salt');
  Directory get _media => Directory('${root.path}/vaultx_media');
  Directory get _photos => Directory('${root.path}/vaultx_breaches');

  Future<bool> exists() => _document.exists();

  /// Decrypts the old vault. Throws [AuthenticationFailure] on a wrong PIN.
  Future<Map<String, Object?>> open(Uint8List pin) async {
    if (!await _salt.exists()) {
      throw const MalformedEnvelope('The old vault is missing its salt file.');
    }
    final salt = await _salt.readAsBytes();
    final stored = await _document.readAsString();
    final key = await Isolate.run(() => _deriveKey(salt, pin));
    final cipher = enc.Encrypter(enc.AES(enc.Key(key), mode: enc.AESMode.cbc));
    try {
      final split = stored.indexOf(':');
      // The oldest files have no IV and used all zeroes. `IV.fromLength` would
      // return random bytes here, which is why v3 could not read them itself.
      final iv = split < 0
          ? enc.IV(Uint8List(16))
          : enc.IV(base64.decode(stored.substring(0, split)));
      final text = cipher.decrypt(
        enc.Encrypted.fromBase64(stored.substring(split + 1)),
        iv: iv,
      );
      return Map<String, Object?>.from(json.decode(text) as Map);
    } catch (_) {
      // Bad padding, bad UTF-8 and bad JSON all mean the same thing here.
      throw const AuthenticationFailure(
        'Wrong PIN, or the old vault is damaged.',
      );
    } finally {
      key.fillRange(0, key.length, 0);
    }
  }

  /// Copies [content] into the open vault. The caller erases the old files
  /// with [erase] once this has returned and the vault is saved.
  Future<LegacyReport> moveInto({
    required Map<String, Object?> content,
    required VaultService service,
    required VaultSession session,
    required VaultDocument document,
    required AccessLog log,
    required Uint8List logPublicKey,
  }) async {
    for (final category in VaultDocument.objects(content['categories'])) {
      final folderId = VaultService.newId();
      document.folders.add(
        Folder(id: folderId, name: _text(category['name'], 'Untitled')),
      );
      for (final entry in VaultDocument.objects(category['entries'])) {
        document.entries.add(
          EntrySecrets.seal(
            session.keys,
            id: VaultService.newId(),
            draft: EntryDraft(
              title: _text(entry['title'], 'Untitled'),
              username: _text(entry['email'], ''),
              password: _text(entry['password'], ''),
              folderId: folderId,
            ),
          ),
        );
      }
    }

    var moved = 0, missing = 0;
    for (final folder in VaultDocument.objects(content['mediaFolders'])) {
      final video = folder['type'] == 'video';
      for (final item in VaultDocument.objects(folder['items'])) {
        final source = _fileAt(item['path']);
        if (source == null || !await source.exists()) {
          missing++;
          continue;
        }
        final id = VaultService.newId();
        final size = await service.storeMedia(session, id, source.openRead());
        final thumbnail = _fileAt(item['thumbnailPath']);
        final hasThumbnail = thumbnail != null && await thumbnail.exists();
        final added = await source.lastModified();
        final media = MediaItem(
          id: id,
          kind: video ? MediaKind.video : MediaKind.photo,
          name: '',
          mimeType: _mimeOf(source.path, video: video),
          size: size,
          addedAt: added,
          hasThumbnail: hasThumbnail,
        );
        if (hasThumbnail) {
          await service.storeMedia(
            session,
            media.thumbnailId,
            thumbnail.openRead(),
          );
        }
        document.media.add(media);
        moved++;
      }
    }

    if (await _photos.exists()) {
      await for (final file in _photos.list()) {
        if (file is! File || !file.path.endsWith('.jpg')) continue;
        await log.add(
          AccessKind.wrongPin,
          publicKey: logPublicKey,
          photo: await file.readAsBytes(),
          at: await file.lastModified(),
        );
      }
    }
    return LegacyReport(
      entries: document.entries.length,
      media: moved,
      mediaMissing: missing,
    );
  }

  Future<void> erase() async {
    await Shredder.shredFile(_document);
    await Shredder.shredFile(_salt);
    await Shredder.shredDirectory(_media);
    await Shredder.shredDirectory(_photos);
  }

  static Uint8List _deriveKey(Uint8List salt, Uint8List pin) {
    List<int> key = [...salt, ...pin];
    for (var i = 0; i < _iterations; i++) {
      key = sha256.convert(key).bytes;
    }
    return Uint8List.fromList(key);
  }

  static File? _fileAt(Object? path) =>
      path is String && path.isNotEmpty ? File(path) : null;

  static String _text(Object? value, String fallback) =>
      value is String && value.isNotEmpty ? value : fallback;

  static String _mimeOf(String path, {required bool video}) =>
      switch (path.toLowerCase().split('.').last) {
        'png' => 'image/png',
        'gif' => 'image/gif',
        'webp' => 'image/webp',
        'mkv' => 'video/x-matroska',
        'mov' => 'video/quicktime',
        '3gp' => 'video/3gpp',
        _ => video ? 'video/mp4' : 'image/jpeg',
      };
}
