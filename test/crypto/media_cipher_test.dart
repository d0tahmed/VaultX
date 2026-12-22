import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sodium/sodium_sumo.dart';
import 'package:vaultx/crypto/crypto_errors.dart';
import 'package:vaultx/crypto/media_cipher.dart';
import 'package:vaultx/crypto/sodium_context.dart';

import '_support.dart';

void main() {
  setUpAll(initCrypto);

  const chunk = 1024;
  const sealedChunk = chunk + MediaCipher.tagLength;

  late Directory work;
  late SecureKey key;

  setUp(() {
    work = Directory.systemTemp.createTempSync('vaultx_media_test');
    key = SodiumContext.instance.sodium.secureRandom(32);
  });
  tearDown(() {
    key.dispose();
    work.deleteSync(recursive: true);
  });

  Future<File> seal(Uint8List content, {int pieces = 700}) async {
    final file = File('${work.path}/${Random().nextInt(1 << 30)}.vxm');
    final length = await MediaCipher.encrypt(
      source: Stream.fromIterable([
        for (var at = 0; at < content.length; at += pieces)
          content.sublist(at, min(at + pieces, content.length)),
      ]),
      destination: file,
      fileKey: key,
      chunkSize: chunk,
    );
    expect(length, content.length);
    return file;
  }

  Future<Uint8List> openAll(File file) async {
    final reader = await MediaReader.open(file: file, fileKey: key);
    try {
      return await reader.read(0, reader.length);
    } finally {
      await reader.close();
    }
  }

  for (final size in [0, 1, chunk - 1, chunk, chunk + 1, 3 * chunk, 10000]) {
    test('round-trips $size bytes', () async {
      final content = filledBytes(size);
      expect(await openAll(await seal(content)), content);
    });
  }

  test('reads any range, in any order', () async {
    final content = filledBytes(20 * chunk + 37);
    final reader = await MediaReader.open(
      file: await seal(content),
      fileKey: key,
    );
    addTearDown(reader.close);
    final random = Random(7);
    final reads = [
      for (var i = 0; i < 200; i++)
        (random.nextInt(content.length), 1 + random.nextInt(4 * chunk)),
    ];
    final results = await Future.wait([
      for (final (offset, count) in reads) reader.read(offset, count),
    ]);
    for (final (i, (offset, count)) in reads.indexed) {
      expect(
        results[i],
        content.sublist(offset, min(offset + count, content.length)),
      );
    }
    expect(await reader.read(content.length, 10), isEmpty);
  });

  test('a file cut at a chunk boundary is refused before any read', () async {
    final file = await seal(filledBytes(5 * chunk));
    final bytes = file.readAsBytesSync();
    file.writeAsBytesSync(
      bytes.sublist(0, MediaCipher.headerLength + 3 * sealedChunk),
    );
    await expectLater(openAll(file), throwsA(isA<AuthenticationFailure>()));
  });

  test('swapped chunks are refused', () async {
    final file = await seal(filledBytes(5 * chunk));
    final bytes = file.readAsBytesSync();
    const first = MediaCipher.headerLength;
    const second = first + sealedChunk;
    final held = bytes.sublist(first, second);
    bytes.setRange(first, second, bytes.sublist(second, second + sealedChunk));
    bytes.setRange(second, second + sealedChunk, held);
    file.writeAsBytesSync(bytes);
    await expectLater(openAll(file), throwsA(isA<AuthenticationFailure>()));
  });

  test('a flipped bit anywhere is refused', () async {
    final file = await seal(filledBytes(3 * chunk));
    final bytes = file.readAsBytesSync();
    for (final at in [14, 30, 1500, bytes.length - 1]) {
      final broken = Uint8List.fromList(bytes)..[at] ^= 4;
      file.writeAsBytesSync(broken);
      await expectLater(openAll(file), throwsA(isA<AuthenticationFailure>()));
    }
  });

  test('another file key does not open it', () async {
    final file = await seal(filledBytes(100));
    final other = SodiumContext.instance.sodium.secureRandom(32);
    addTearDown(other.dispose);
    await expectLater(
      MediaReader.open(file: file, fileKey: other),
      throwsA(isA<AuthenticationFailure>()),
    );
  });

  test('a header asking for a huge chunk is refused', () async {
    final file = await seal(filledBytes(100));
    final bytes = file.readAsBytesSync();
    ByteData.sublistView(bytes).setUint32(8, 1 << 30, Endian.little);
    file.writeAsBytesSync(bytes);
    await expectLater(openAll(file), throwsA(isA<UnsupportedEnvelope>()));
  });

  test('an interrupted import leaves nothing behind', () async {
    final file = File('${work.path}/never.vxm');
    Stream<List<int>> failing() async* {
      yield filledBytes(5000);
      throw const FileSystemException('pulled out');
    }

    await expectLater(
      MediaCipher.encrypt(source: failing(), destination: file, fileKey: key),
      throwsA(isA<FileSystemException>()),
    );
    expect(work.listSync(), isEmpty);
  });

  test('a closed reader refuses to read', () async {
    final reader = await MediaReader.open(
      file: await seal(filledBytes(100)),
      fileKey: key,
    );
    await reader.close();
    await expectLater(reader.read(0, 1), throwsA(isA<KeyUnavailable>()));
  });
}
