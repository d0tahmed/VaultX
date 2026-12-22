import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:sodium/sodium_sumo.dart';

import 'crypto_errors.dart';
import 'sodium_context.dart';

/// Encrypts photos and videos so they can be read from any position.
///
/// A video player seeks constantly, so the file is split into chunks that can
/// each be opened alone. The nonce ties every chunk to its place in the file:
///
/// ```text
///   header   0  4  magic 'VXM2'
///            4  1  format version
///            5  3  reserved (must be 0)
///            8  4  plaintext chunk size, uint32 little-endian
///           12 15  random nonce prefix
///           27  1  reserved (must be 0)
///   chunk i     XChaCha20-Poly1305(nonce = prefix || last || i, aad = header)
/// ```
///
/// Reordered or spliced chunks fail because the index is wrong. A file cut
/// short fails because its new final chunk was not sealed as the last one, and
/// [MediaReader.open] checks that before handing out a single byte. Keys are
/// per file, so chunks cannot be moved between files either.
abstract final class MediaCipher {
  static const List<int> _magic = [0x56, 0x58, 0x4D, 0x32]; // VXM2
  static const int formatVersion = 1;
  static const int headerLength = 28;
  static const int _prefixOffset = 12;
  static const int _prefixLength = 15;
  static const int tagLength = 16;

  static const int defaultChunkSize = 256 * 1024;
  static const int _minChunkSize = 1024;
  static const int _maxChunkSize = 4 * 1024 * 1024;

  static SodiumSumo get _sodium => SodiumContext.instance.sodium;
  static Aead get _aead => _sodium.crypto.aeadXChaCha20Poly1305IETF;

  /// Encrypts [source] into [destination] without holding it all in memory.
  ///
  /// Written to a side file and renamed, so an interrupted import never leaves
  /// something that looks like a finished one. Returns the plaintext length.
  static Future<int> encrypt({
    required Stream<List<int>> source,
    required File destination,
    required SecureKey fileKey,
    int chunkSize = defaultChunkSize,
  }) async {
    final header = _buildHeader(chunkSize);
    final partial = File('${destination.path}.part');
    final out = await partial.open(mode: FileMode.writeOnly);
    var finished = false;
    final pending = Uint8List(chunkSize);
    var filled = 0, index = 0, total = 0;
    try {
      await out.writeFrom(header);
      await for (final piece in source) {
        var offset = 0;
        while (offset < piece.length) {
          // A full chunk is only written once more data proves it is not last.
          if (filled == chunkSize) {
            await out.writeFrom(
              _sealChunk(header, pending, index++, last: false, key: fileKey),
            );
            filled = 0;
          }
          final take = math.min(chunkSize - filled, piece.length - offset);
          pending.setRange(filled, filled + take, piece, offset);
          filled += take;
          offset += take;
          total += take;
        }
      }
      await out.writeFrom(
        _sealChunk(
          header,
          Uint8List.sublistView(pending, 0, filled),
          index,
          last: true,
          key: fileKey,
        ),
      );
      await out.flush();
      finished = true;
    } finally {
      pending.fillRange(0, pending.length, 0);
      await out.close();
      if (!finished && await partial.exists()) await partial.delete();
    }
    await partial.rename(destination.path);
    return total;
  }

  static Uint8List _sealChunk(
    Uint8List header,
    Uint8List plaintext,
    int index, {
    required bool last,
    required SecureKey key,
  }) => _aead.encrypt(
    message: plaintext,
    nonce: _nonce(header, index, last: last),
    key: key,
    additionalData: header,
  );

  static Uint8List _openChunk(
    Uint8List header,
    Uint8List sealed,
    int index, {
    required bool last,
    required SecureKey key,
  }) {
    try {
      return _aead.decrypt(
        cipherText: sealed,
        nonce: _nonce(header, index, last: last),
        key: key,
        additionalData: header,
      );
    } on SodiumException {
      throw const AuthenticationFailure();
    }
  }

  static Uint8List _nonce(Uint8List header, int index, {required bool last}) {
    final nonce = Uint8List(24)
      ..setRange(0, _prefixLength, header, _prefixOffset);
    nonce[_prefixLength] = last ? 1 : 0;
    ByteData.sublistView(nonce).setUint64(16, index, Endian.little);
    return nonce;
  }

  static Uint8List _buildHeader(int chunkSize) {
    if (chunkSize < _minChunkSize || chunkSize > _maxChunkSize) {
      throw ArgumentError.value(chunkSize, 'chunkSize');
    }
    final header = Uint8List(headerLength)..setRange(0, 4, _magic);
    header[4] = formatVersion;
    ByteData.sublistView(header).setUint32(8, chunkSize, Endian.little);
    header.setRange(
      _prefixOffset,
      _prefixOffset + _prefixLength,
      _sodium.randombytes.buf(_prefixLength),
    );
    return header;
  }

  static int _parseChunkSize(Uint8List header) {
    if (header.length < headerLength) {
      throw const MalformedEnvelope('Media file is truncated.');
    }
    for (var i = 0; i < _magic.length; i++) {
      if (header[i] != _magic[i]) {
        throw const MalformedEnvelope('Not a VaultX media file.');
      }
    }
    if (header[4] != formatVersion) {
      throw UnsupportedEnvelope('Media format v${header[4]} is unknown.');
    }
    if (header[5] | header[6] | header[7] | header[27] != 0) {
      throw const UnsupportedEnvelope('Unknown media header flags set.');
    }
    final size = ByteData.sublistView(header).getUint32(8, Endian.little);
    // A hostile header must not be able to drive a huge allocation.
    if (size < _minChunkSize || size > _maxChunkSize) {
      throw const UnsupportedEnvelope('Media chunk size is out of range.');
    }
    return size;
  }
}

/// Random access to one encrypted media file.
///
/// Holds its own copy of the file key and a few decrypted chunks, both wiped
/// on [close]. Calls may overlap; reads are queued on a single file handle.
final class MediaReader {
  MediaReader._(
    this._file,
    this._header,
    this._key,
    this._chunkSize,
    this._size,
  ) : _chunks = math.max(
        1,
        (_size - MediaCipher.headerLength + _sealedChunk(_chunkSize) - 1) ~/
            _sealedChunk(_chunkSize),
      );

  final RandomAccessFile _file;
  final Uint8List _header;
  final SecureKey _key;
  final int _chunkSize;
  final int _size;
  final int _chunks;

  static const int _cachedChunks = 4;
  final LinkedHashMap<int, Uint8List> _cache = LinkedHashMap();
  Future<void> _queue = Future.value();
  bool _closed = false;

  static int _sealedChunk(int chunkSize) => chunkSize + MediaCipher.tagLength;

  /// Plaintext length in bytes.
  int get length =>
      _size - MediaCipher.headerLength - _chunks * MediaCipher.tagLength;

  /// Opens [file], proving first that it is complete.
  static Future<MediaReader> open({
    required File file,
    required SecureKey fileKey,
  }) async {
    final handle = await file.open();
    final key = fileKey.copy();
    try {
      final size = await handle.length();
      final header = await handle.read(MediaCipher.headerLength);
      final chunkSize = MediaCipher._parseChunkSize(header);
      final reader = MediaReader._(handle, header, key, chunkSize, size);
      await reader._load(reader._chunks - 1);
      return reader;
    } catch (_) {
      key.dispose();
      await handle.close();
      rethrow;
    }
  }

  /// Reads up to [count] bytes at [offset]. Returns fewer only at the end.
  Future<Uint8List> read(int offset, int count) => _enqueue(() async {
    final end = math.min(offset + count, length);
    if (offset < 0 || offset >= end) return Uint8List(0);
    final out = Uint8List(end - offset);
    var position = offset;
    while (position < end) {
      final chunk = await _load(position ~/ _chunkSize);
      final within = position % _chunkSize;
      final take = math.min(chunk.length - within, end - position);
      out.setRange(position - offset, position - offset + take, chunk, within);
      position += take;
    }
    return out;
  });

  /// Streams the whole file, for exports.
  Stream<Uint8List> readAll() async* {
    for (var at = 0; at < length; at += _chunkSize) {
      yield await read(at, _chunkSize);
    }
  }

  Future<void> close() => _enqueue(() async {
    if (_closed) return;
    _closed = true;
    for (final chunk in _cache.values) {
      chunk.fillRange(0, chunk.length, 0);
    }
    _cache.clear();
    _key.dispose();
    await _file.close();
  });

  Future<T> _enqueue<T>(Future<T> Function() work) {
    final result = _queue.then((_) => work());
    _queue = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  Future<Uint8List> _load(int index) async {
    if (_closed) throw const KeyUnavailable();
    final cached = _cache.remove(index);
    if (cached != null) return _cache[index] = cached;

    final sealedSize = _sealedChunk(_chunkSize);
    await _file.setPosition(MediaCipher.headerLength + index * sealedSize);
    final sealed = await _file.read(sealedSize);
    if (sealed.length < MediaCipher.tagLength) {
      throw const MalformedEnvelope('Media file is truncated.');
    }
    final chunk = MediaCipher._openChunk(
      _header,
      sealed,
      index,
      last: index == _chunks - 1,
      key: _key,
    );
    while (_cache.length >= _cachedChunks) {
      final evicted = _cache.remove(_cache.keys.first)!;
      evicted.fillRange(0, evicted.length, 0);
    }
    return _cache[index] = chunk;
  }
}
