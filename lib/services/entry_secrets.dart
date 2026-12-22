import 'dart:convert';
import 'dart:typed_data';

import '../crypto/key_hierarchy.dart';
import '../crypto/secure_envelope.dart';
import '../models/vault_document.dart';
import 'password_strength.dart';

/// What the user types into the entry editor.
final class EntryDraft {
  const EntryDraft({
    required this.title,
    this.username = '',
    this.website = '',
    this.password = '',
    this.notes = '',
    this.folderId,
  });

  final String title;
  final String username;
  final String website;
  final String password;
  final String notes;
  final String? folderId;
}

/// Seals and opens the secret fields of entries.
abstract final class EntrySecrets {
  /// Builds a stored entry from [draft], replacing [previous] if given.
  static Entry seal(
    KeyHierarchy keys, {
    required String id,
    required EntryDraft draft,
    Entry? previous,
    DateTime? now,
  }) {
    final time = now ?? DateTime.now();
    final password = Uint8List.fromList(utf8.encode(draft.password));
    try {
      final fingerprint = password.isEmpty
          ? ''
          : base64.encode(keys.fingerprint(password));
      final samePassword =
          previous != null && previous.fingerprint == fingerprint;
      return Entry(
        id: id,
        folderId: draft.folderId,
        title: draft.title.trim(),
        username: draft.username.trim(),
        website: draft.website.trim(),
        sealedPassword: _seal(keys, id, 'password', draft.password),
        sealedNotes: _seal(keys, id, 'notes', draft.notes),
        fingerprint: fingerprint,
        strength: PasswordStrength.estimate(draft.password),
        createdAt: previous?.createdAt ?? time,
        changedAt: samePassword ? previous.changedAt : time,
        leaks: samePassword ? previous.leaks : null,
        leaksCheckedAt: samePassword ? previous.leaksCheckedAt : null,
      );
    } finally {
      password.fillRange(0, password.length, 0);
    }
  }

  static String password(KeyHierarchy keys, Entry entry) =>
      _open(keys, entry.id, 'password', entry.sealedPassword);

  static String notes(KeyHierarchy keys, Entry entry) =>
      _open(keys, entry.id, 'notes', entry.sealedNotes);

  /// The password as bytes the caller can wipe.
  static Uint8List passwordBytes(KeyHierarchy keys, Entry entry) =>
      _openBytes(keys, entry.id, 'password', entry.sealedPassword);

  static String _seal(KeyHierarchy keys, String id, String field, String text) {
    if (text.isEmpty) return '';
    final key = keys.deriveEntryKey('$id/$field');
    final bytes = Uint8List.fromList(utf8.encode(text));
    try {
      return base64.encode(
        SecureEnvelope.sealWithKey(key: key, plaintext: bytes),
      );
    } finally {
      bytes.fillRange(0, bytes.length, 0);
      key.dispose();
    }
  }

  static String _open(
    KeyHierarchy keys,
    String id,
    String field,
    String sealed,
  ) {
    final bytes = _openBytes(keys, id, field, sealed);
    try {
      return utf8.decode(bytes);
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  }

  static Uint8List _openBytes(
    KeyHierarchy keys,
    String id,
    String field,
    String sealed,
  ) {
    if (sealed.isEmpty) return Uint8List(0);
    final key = keys.deriveEntryKey('$id/$field');
    try {
      return SecureEnvelope.openWithKey(
        key: key,
        envelope: base64.decode(sealed),
      );
    } finally {
      key.dispose();
    }
  }
}
