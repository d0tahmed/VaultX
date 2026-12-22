import 'dart:convert';

/// One saved login. Password and notes stay sealed; see [Entry.sealedPassword].
final class Entry {
  const Entry({
    required this.id,
    required this.folderId,
    required this.title,
    required this.username,
    required this.website,
    required this.sealedPassword,
    required this.sealedNotes,
    required this.fingerprint,
    required this.strength,
    required this.createdAt,
    required this.changedAt,
    this.leaks,
    this.leaksCheckedAt,
  });

  final String id;
  final String? folderId;
  final String title;
  final String username;
  final String website;

  /// Base64 envelope under this entry's own key. Empty when nothing is set.
  final String sealedPassword;
  final String sealedNotes;

  /// Keyed hash of the password, equal for equal passwords.
  final String fingerprint;

  /// Estimated guesses, as a power of ten.
  final double strength;

  final DateTime createdAt;

  /// When the password itself last changed.
  final DateTime changedAt;

  /// Times this password appears in known leaks. Null until checked.
  final int? leaks;
  final DateTime? leaksCheckedAt;

  bool get hasPassword => sealedPassword.isNotEmpty;
  bool get hasNotes => sealedNotes.isNotEmpty;

  Entry withLeaks(int count, DateTime at) => _copy(leaks: count, checkedAt: at);

  Entry inFolder(String? folder) => Entry(
    id: id,
    folderId: folder,
    title: title,
    username: username,
    website: website,
    sealedPassword: sealedPassword,
    sealedNotes: sealedNotes,
    fingerprint: fingerprint,
    strength: strength,
    createdAt: createdAt,
    changedAt: changedAt,
    leaks: leaks,
    leaksCheckedAt: leaksCheckedAt,
  );

  Entry _copy({int? leaks, DateTime? checkedAt}) => Entry(
    id: id,
    folderId: folderId,
    title: title,
    username: username,
    website: website,
    sealedPassword: sealedPassword,
    sealedNotes: sealedNotes,
    fingerprint: fingerprint,
    strength: strength,
    createdAt: createdAt,
    changedAt: changedAt,
    leaks: leaks ?? this.leaks,
    leaksCheckedAt: checkedAt ?? leaksCheckedAt,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'folder': folderId,
    'title': title,
    'username': username,
    'website': website,
    'password': sealedPassword,
    'notes': sealedNotes,
    'fp': fingerprint,
    'strength': strength,
    'created': createdAt.millisecondsSinceEpoch,
    'changed': changedAt.millisecondsSinceEpoch,
    'leaks': leaks,
    'leaksAt': leaksCheckedAt?.millisecondsSinceEpoch,
  };

  factory Entry.fromJson(Map<String, Object?> json) => Entry(
    id: json['id']! as String,
    folderId: json['folder'] as String?,
    title: json['title'] as String? ?? '',
    username: json['username'] as String? ?? '',
    website: json['website'] as String? ?? '',
    sealedPassword: json['password'] as String? ?? '',
    sealedNotes: json['notes'] as String? ?? '',
    fingerprint: json['fp'] as String? ?? '',
    strength: (json['strength'] as num?)?.toDouble() ?? 0,
    createdAt: _date(json['created']) ?? DateTime.now(),
    changedAt: _date(json['changed']) ?? DateTime.now(),
    leaks: json['leaks'] as int?,
    leaksCheckedAt: _date(json['leaksAt']),
  );
}

final class Folder {
  const Folder({required this.id, required this.name});
  final String id;
  final String name;

  Map<String, Object?> toJson() => {'id': id, 'name': name};

  factory Folder.fromJson(Map<String, Object?> json) => Folder(
    id: json['id']! as String,
    name: json['name'] as String? ?? 'Untitled',
  );
}

enum MediaKind { photo, video }

/// A photo or video. The bytes live in their own encrypted files.
final class MediaItem {
  const MediaItem({
    required this.id,
    required this.kind,
    required this.name,
    required this.mimeType,
    required this.size,
    required this.addedAt,
    required this.hasThumbnail,
    this.durationMs,
  });

  final String id;
  final MediaKind kind;
  final String name;
  final String mimeType;
  final int size;
  final DateTime addedAt;
  final bool hasThumbnail;
  final int? durationMs;

  String get thumbnailId => '${id}_thumb';

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind.name,
    'name': name,
    'mime': mimeType,
    'size': size,
    'added': addedAt.millisecondsSinceEpoch,
    'thumb': hasThumbnail,
    'duration': durationMs,
  };

  factory MediaItem.fromJson(Map<String, Object?> json) => MediaItem(
    id: json['id']! as String,
    kind: json['kind'] == MediaKind.video.name
        ? MediaKind.video
        : MediaKind.photo,
    name: json['name'] as String? ?? '',
    mimeType: json['mime'] as String? ?? 'application/octet-stream',
    size: json['size'] as int? ?? 0,
    addedAt: _date(json['added']) ?? DateTime.now(),
    hasThumbnail: json['thumb'] as bool? ?? false,
    durationMs: json['duration'] as int?,
  );
}

/// Everything inside the encrypted vault file.
final class VaultDocument {
  VaultDocument({
    List<Entry>? entries,
    List<Folder>? folders,
    List<MediaItem>? media,
    this.mediaKey,
    this.leakChecksAllowed = false,
    this.lockAfterSeconds = 30,
    this.lastPinUnlock,
    this.lastBackup,
  }) : entries = entries ?? [],
       folders = folders ?? [],
       media = media ?? [];

  static const int version = 5;

  final List<Entry> entries;
  final List<Folder> folders;
  final List<MediaItem> media;

  /// Serialised media lock; see `MediaLock`. Null until media is first used.
  Map<String, Object?>? mediaKey;

  /// Kept inside the vault so nobody can switch it on from outside.
  bool leakChecksAllowed;

  /// Seconds in the background before the vault locks. 0 locks at once.
  int lockAfterSeconds;

  DateTime? lastPinUnlock;
  DateTime? lastBackup;

  Map<String, Object?> toJson() => {
    'version': version,
    'entries': [for (final entry in entries) entry.toJson()],
    'folders': [for (final folder in folders) folder.toJson()],
    'media': [for (final item in media) item.toJson()],
    'mediaKey': mediaKey,
    'leakChecks': leakChecksAllowed,
    'lockAfter': lockAfterSeconds,
    'lastPin': lastPinUnlock?.millisecondsSinceEpoch,
    'lastBackup': lastBackup?.millisecondsSinceEpoch,
  };

  factory VaultDocument.fromJson(Map<String, Object?> json) => VaultDocument(
    entries: [for (final e in objects(json['entries'])) Entry.fromJson(e)],
    folders: [for (final f in objects(json['folders'])) Folder.fromJson(f)],
    media: [for (final m in objects(json['media'])) MediaItem.fromJson(m)],
    mediaKey: json['mediaKey'] is Map
        ? Map<String, Object?>.from(json['mediaKey']! as Map)
        : null,
    leakChecksAllowed: json['leakChecks'] as bool? ?? false,
    lockAfterSeconds: json['lockAfter'] as int? ?? 30,
    lastPinUnlock: _date(json['lastPin']),
    lastBackup: _date(json['lastBackup']),
  );

  static List<Map<String, Object?>> objects(Object? value) => value is List
      ? [
          for (final item in value)
            if (item is Map) Map<String, Object?>.from(item),
        ]
      : const [];
}

DateTime? _date(Object? millis) =>
    millis is int ? DateTime.fromMillisecondsSinceEpoch(millis) : null;

/// Encodes to UTF-8 without keeping an intermediate string around.
List<int> encodeJson(Object? value) => JsonUtf8Encoder().convert(value);
