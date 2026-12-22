import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter_test/flutter_test.dart';
import 'package:vaultx/crypto/crypto_errors.dart';
import 'package:vaultx/models/vault_document.dart';
import 'package:vaultx/services/access_log.dart';
import 'package:vaultx/services/entry_secrets.dart';
import 'package:vaultx/services/legacy_vault.dart';

import '../crypto/_support.dart';
import '_support.dart';

/// Writes a vault in exactly the format VaultX 3 produced.
Future<void> writeLegacyVault({
  required Directory root,
  required String pin,
  required Map<String, Object?> document,
  bool withoutIv = false,
}) async {
  final salt = Uint8List.fromList(List.generate(32, (i) => (i * 7) % 256));
  await File('${root.path}/vaultx_install.salt').writeAsBytes(salt);
  List<int> key = [...salt, ...utf8.encode(pin)];
  for (var i = 0; i < 100000; i++) {
    key = sha256.convert(key).bytes;
  }
  final cipher = enc.Encrypter(
    enc.AES(enc.Key(Uint8List.fromList(key)), mode: enc.AESMode.cbc),
  );
  final iv = withoutIv ? enc.IV(Uint8List(16)) : enc.IV.fromSecureRandom(16);
  final sealed = cipher.encrypt(json.encode(document), iv: iv);
  await File('${root.path}/vaultx_core.enc').writeAsString(
    withoutIv ? sealed.base64 : '${base64.encode(iv.bytes)}:${sealed.base64}',
  );
}

void main() {
  setUpAll(initCrypto);

  late Bench bench;
  late Directory oldRoot;
  late LegacyVault legacy;

  setUp(() async {
    bench = await Bench.open();
    oldRoot = Directory.systemTemp.createTempSync('vaultx_v3');
    legacy = LegacyVault(oldRoot);
  });
  tearDown(() {
    bench.close();
    if (oldRoot.existsSync()) oldRoot.deleteSync(recursive: true);
  });

  Map<String, Object?> sample() => {
    'categories': [
      {
        'id': 'c1',
        'name': 'Social',
        'entries': [
          {
            'id': 'e1',
            'title': 'Netflix',
            'email': 'a@b.c',
            'password': 'hunter2',
          },
          {
            'id': 'e2',
            'title': 'Reddit',
            'email': 'a@b.c',
            'password': 'swordfish',
          },
        ],
      },
    ],
    'mediaFolders': [
      {
        'id': 'f1',
        'name': 'Videos',
        'type': 'video',
        'items': [
          {
            'id': 'm1',
            'path': '${oldRoot.path}/vaultx_media/one.mov',
            'thumbnailPath': '${oldRoot.path}/vaultx_media/thumb_one.jpg',
          },
          {'id': 'm2', 'path': '${oldRoot.path}/vaultx_media/gone.mp4'},
        ],
      },
    ],
  };

  test('reports whether an old vault is present', () async {
    expect(await legacy.exists(), isFalse);
    await writeLegacyVault(root: oldRoot, pin: '123456', document: sample());
    expect(await legacy.exists(), isTrue);
  });

  test('a wrong PIN is refused and leaves the old vault alone', () async {
    await writeLegacyVault(root: oldRoot, pin: '123456', document: sample());
    await expectLater(
      legacy.open(secretOf('654321')),
      throwsA(isA<AuthenticationFailure>()),
    );
    expect(await legacy.exists(), isTrue);
  });

  test('reads the oldest format, which v3 itself could not', () async {
    await writeLegacyVault(
      root: oldRoot,
      pin: '123456',
      document: sample(),
      withoutIv: true,
    );
    final content = await legacy.open(secretOf('123456'));
    expect(content['categories'], hasLength(1));
  });

  test(
    'moves entries, media and intruder photos, then erases the rest',
    () async {
      Directory('${oldRoot.path}/vaultx_media').createSync();
      File('${oldRoot.path}/vaultx_media/one.mov').writeAsStringSync('video');
      File('${oldRoot.path}/vaultx_media/thumb_one.jpg')
          .writeAsStringSync('thumb');
      Directory('${oldRoot.path}/vaultx_breaches').createSync();
      File('${oldRoot.path}/vaultx_breaches/a.jpg').writeAsStringSync('face');
      await writeLegacyVault(root: oldRoot, pin: '123456', document: sample());

      final document = VaultDocument();
      final session = await bench.create(document: document);
      addTearDown(session.dispose);
      final log = AccessLog(Directory('${bench.root.path}/log'));
      final report = await legacy.moveInto(
        content: await legacy.open(secretOf('123456')),
        service: bench.service,
        session: session,
        document: document,
        log: log,
        logPublicKey: (await bench.service.lockState()).logPublicKey,
      );
      await bench.service.saveDocument(session, document);
      await legacy.erase();

      expect(report.entries, 2);
      expect(report.media, 1);
      expect(report.mediaMissing, 1);

      final loaded = await bench.service.loadDocument(session);
      expect(loaded.folders.single.name, 'Social');
      expect(loaded.entries.first.username, 'a@b.c');
      expect(loaded.entries.first.folderId, loaded.folders.single.id);
      expect(
        EntrySecrets.password(session.keys, loaded.entries.first),
        'hunter2',
      );
      final item = loaded.media.single;
      expect(item.mimeType, 'video/quicktime');
      expect(await bench.service.loadMedia(session, item.id), bytesOf('video'));
      expect(
        await bench.service.loadMedia(session, item.thumbnailId),
        bytesOf('thumb'),
      );
      final records = await log.read(session.keys);
      expect(records.single.photo, bytesOf('face'));
      expect(oldRoot.listSync(), isEmpty);
    },
  );
}
