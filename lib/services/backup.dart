import 'dart:convert';
import 'dart:typed_data';

import '../crypto/crypto_errors.dart';
import '../crypto/kdf_profile.dart';
import '../crypto/key_hierarchy.dart';
import '../crypto/secure_envelope.dart';
import '../crypto/sodium_context.dart';
import '../models/vault_document.dart';
import 'entry_secrets.dart';

/// One entry as it travels inside a backup.
typedef BackupEntry = ({
  String id,
  EntryDraft draft,
  DateTime created,
  DateTime changed,
});

final class BackupContent {
  const BackupContent({required this.folders, required this.entries});
  final List<Folder> folders;
  final List<BackupEntry> entries;
}

/// Encrypted, portable copies of the saved passwords.
///
/// A backup has to open on a phone that does not have this one's keystore, so
/// it is protected by a passphrase and Argon2id alone. That is why the
/// passphrase must be a good one.
abstract final class Backup {
  static const String mimeType = 'application/octet-stream';
  static const String _marker = 'vaultx-backup';

  /// Guesses a passphrase must withstand, as a power of ten.
  static const double minimumStrength = 11;

  static String fileName(DateTime now) {
    String two(int n) => n.toString().padLeft(2, '0');
    return 'vaultx-${now.year}-${two(now.month)}-${two(now.day)}.vxb';
  }

  static Future<Uint8List> seal({
    required KeyHierarchy keys,
    required VaultDocument document,
    required Uint8List passphrase,
    KdfProfile profile = KdfProfile.balanced,
  }) async {
    final plaintext = Uint8List.fromList(
      encodeJson({
        'format': _marker,
        'version': 1,
        'folders': [for (final folder in document.folders) folder.toJson()],
        'entries': [
          for (final entry in document.entries)
            {
              'id': entry.id,
              'folder': entry.folderId,
              'title': entry.title,
              'username': entry.username,
              'website': entry.website,
              'password': EntrySecrets.password(keys, entry),
              'notes': EntrySecrets.notes(keys, entry),
              'created': entry.createdAt.millisecondsSinceEpoch,
              'changed': entry.changedAt.millisecondsSinceEpoch,
            },
        ],
      }),
    );
    try {
      return await SodiumContext.runIsolated(
        (_) => SecureEnvelope.sealWithPassword(
          password: passphrase,
          plaintext: plaintext,
          profile: profile,
        ),
      );
    } finally {
      plaintext.fillRange(0, plaintext.length, 0);
    }
  }

  /// Throws [AuthenticationFailure] for a wrong passphrase and
  /// [MalformedEnvelope] for a file that is not a backup.
  static Future<BackupContent> open({
    required Uint8List file,
    required Uint8List passphrase,
  }) async {
    final plaintext = await SodiumContext.runIsolated(
      (_) =>
          SecureEnvelope.openWithPassword(password: passphrase, envelope: file),
    );
    final Object? root;
    try {
      root = json.decode(utf8.decode(plaintext));
    } on FormatException {
      throw const MalformedEnvelope('That backup is damaged.');
    } finally {
      plaintext.fillRange(0, plaintext.length, 0);
    }
    if (root is! Map || root['format'] != _marker) {
      throw const MalformedEnvelope('That file is not a VaultX backup.');
    }
    if (root['version'] != 1) {
      throw const UnsupportedEnvelope('That backup needs a newer VaultX.');
    }
    DateTime date(Object? value) => value is int
        ? DateTime.fromMillisecondsSinceEpoch(value)
        : DateTime.now();
    String text(Object? value) => value is String ? value : '';
    return BackupContent(
      folders: [
        for (final folder in VaultDocument.objects(root['folders']))
          Folder.fromJson(folder),
      ],
      entries: [
        for (final entry in VaultDocument.objects(root['entries']))
          (
            id: entry['id']! as String,
            draft: EntryDraft(
              title: text(entry['title']),
              username: text(entry['username']),
              website: text(entry['website']),
              password: text(entry['password']),
              notes: text(entry['notes']),
              folderId: entry['folder'] as String?,
            ),
            created: date(entry['created']),
            changed: date(entry['changed']),
          ),
      ],
    );
  }

  /// Adds [content] to [document]. An entry already present is replaced only
  /// by a newer one. Returns how many were added or updated.
  static int merge({
    required KeyHierarchy keys,
    required VaultDocument document,
    required BackupContent content,
  }) {
    for (final folder in content.folders) {
      if (!document.folders.any((held) => held.id == folder.id)) {
        document.folders.add(folder);
      }
    }
    var changes = 0;
    for (final incoming in content.entries) {
      final at = document.entries.indexWhere((held) => held.id == incoming.id);
      if (at >= 0 &&
          !incoming.changed.isAfter(document.entries[at].changedAt)) {
        continue;
      }
      final sealed = EntrySecrets.seal(
        keys,
        id: incoming.id,
        draft: incoming.draft,
        previous: at >= 0 ? document.entries[at] : null,
        now: incoming.changed,
      );
      if (at >= 0) {
        document.entries[at] = sealed;
      } else {
        document.entries.add(sealed);
      }
      changes++;
    }
    return changes;
  }
}
