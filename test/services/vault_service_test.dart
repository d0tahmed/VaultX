import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vaultx/crypto/crypto_errors.dart';
import 'package:vaultx/crypto/key_hierarchy.dart';
import 'package:vaultx/crypto/pin_lock.dart';
import 'package:vaultx/crypto/recovery_code.dart';
import 'package:vaultx/crypto/sodium_context.dart';
import 'package:vaultx/models/vault_document.dart';
import 'package:vaultx/services/entry_secrets.dart';
import 'package:vaultx/services/vault_service.dart';

import '../crypto/_support.dart';
import '_support.dart';

void main() {
  setUpAll(initCrypto);

  late Bench bench;
  setUp(() async => bench = await Bench.open());
  tearDown(() => bench.close());

  group('unlocking', () {
    test('the right PIN opens the vault', () async {
      (await bench.create()).dispose();
      final session = await bench.service.unlock(secretOf('482913'));
      addTearDown(session.dispose);
      expect(session.isOpen, isTrue);
    });

    test('a wrong PIN is refused and says how many tries are left', () async {
      (await bench.create()).dispose();
      await expectLater(
        bench.service.unlock(secretOf('000000')),
        throwsA(isA<WrongSecret>().having((e) => e.attemptsLeft, 'left', 2)),
      );
    });

    test('a correct PIN restores the full number of tries', () async {
      (await bench.create()).dispose();
      await expectLater(
        bench.service.unlock(secretOf('000000')),
        throwsA(isA<WrongSecret>()),
      );
      (await bench.service.unlock(secretOf('482913'))).dispose();
      expect((await bench.service.lockState()).attemptsLeft, 3);
      expect(await bench.gate.aliases(), hasLength(3));
    });
  });

  group('the limit on wrong PINs', () {
    Future<void> guess(String pin) async {
      try {
        (await bench.service.unlock(secretOf(pin))).dispose();
      } on WrongSecret {
        // Expected.
      }
    }

    test('the last wrong PIN erases everything', () async {
      (await bench.create()).dispose();
      await guess('000000');
      await guess('000001');
      await expectLater(
        bench.service.unlock(secretOf('000002')),
        throwsA(isA<VaultErased>()),
      );
      expect(bench.root.existsSync(), isFalse);
      expect(await bench.gate.aliases(), isEmpty);
    });

    test('with erasing off, the PIN dies but the recovery key works', () async {
      (await bench.create()).dispose();
      await bench.preferences.setEraseWhenExhausted(false);
      await guess('000000');
      await guess('000001');
      await expectLater(
        bench.service.unlock(secretOf('000002')),
        throwsA(isA<AttemptsExhausted>()),
      );
      await expectLater(
        bench.service.unlock(secretOf('482913')),
        throwsA(isA<AttemptKeysLost>()),
        reason: 'even the correct PIN is useless without attempt keys',
      );
      final session = await bench.service.unlockWithRecovery(bench.recovery);
      addTearDown(session.dispose);
      expect(session.isOpen, isTrue);
    });

    test('restoring the files does not restore the tries', () async {
      (await bench.create()).dispose();
      await bench.preferences.setEraseWhenExhausted(false);
      final saved = bench.service.keyringFile.readAsBytesSync();

      await guess('000000');
      await guess('000001');
      bench.service.keyringFile.writeAsBytesSync(saved);
      expect((await bench.service.lockState()).attemptsLeft, 3);

      await expectLater(
        bench.service.unlock(secretOf('000002')),
        throwsA(isA<AttemptsExhausted>()),
      );
      expect(bench.gate.answered, 3, reason: 'three keys, three guesses');
    });

    test(
      'files copied to another device give nothing to guess against',
      () async {
        (await bench.create()).dispose();
        final thief = await Bench.open();
        addTearDown(thief.close);
        thief.service.keyringFile.writeAsBytesSync(
          bench.service.keyringFile.readAsBytesSync(),
        );
        thief.service.documentFile.writeAsBytesSync(
          bench.service.documentFile.readAsBytesSync(),
        );
        await expectLater(
          thief.service.unlock(secretOf('482913')),
          throwsA(isA<AttemptKeysLost>()),
        );
      },
    );

    test('a keystore reset never erases the vault', () async {
      (await bench.create()).dispose();
      for (final alias in await bench.gate.aliases()) {
        await bench.gate.destroy(alias);
      }
      await expectLater(
        bench.service.unlock(secretOf('482913')),
        throwsA(isA<AttemptKeysLost>()),
      );
      expect(bench.service.documentFile.existsSync(), isTrue);
    });

    test('weakened Argon2 settings are refused', () async {
      (await bench.create()).dispose();
      final file = bench.service.keyringFile;
      final keyring = json.decode(file.readAsStringSync()) as Map;
      (keyring['pin'] as Map)['mem'] = 8192;
      file.writeAsStringSync(json.encode(keyring));
      await expectLater(
        bench.service.unlock(secretOf('482913')),
        throwsA(isA<UnsupportedEnvelope>()),
      );
      expect(bench.gate.answered, 0);
    });
  });

  group('waiting between tries', () {
    setUp(() async => bench = await Bench.open(attempts: 8, waitingFrom: 2));

    Future<void> wrong() => expectLater(
      bench.service.unlock(secretOf('000000')),
      throwsA(isA<WrongSecret>()),
    );

    test('starts after a few mistakes and doubles', () async {
      (await bench.create()).dispose();
      await wrong();
      expect(await bench.service.remainingWait(), Duration.zero);
      await wrong();
      expect(await bench.service.remainingWait(), const Duration(seconds: 30));
      await expectLater(
        bench.service.unlock(secretOf('482913')),
        throwsA(isA<CoolingDown>()),
      );
      bench.clock.elapsedMs += 30000;
      await wrong();
      expect(await bench.service.remainingWait(), const Duration(minutes: 1));
    });

    test('a reboot starts the wait over', () async {
      (await bench.create()).dispose();
      await wrong();
      await wrong();
      bench.clock
        ..boot = 2
        ..elapsedMs = 90000000;
      expect(await bench.service.remainingWait(), const Duration(seconds: 30));
      bench.clock.elapsedMs += 29000;
      expect(await bench.service.remainingWait(), const Duration(seconds: 1));
    });

    test('attempts made during a wait cost nothing', () async {
      (await bench.create()).dispose();
      await wrong();
      await wrong();
      final before = bench.gate.answered;
      await expectLater(
        bench.service.unlock(secretOf('000000')),
        throwsA(isA<CoolingDown>()),
      );
      expect(bench.gate.answered, before);
    });
  });

  group('credentials', () {
    test(
      'changing the PIN retires the old one, saved copies included',
      () async {
        final session = await bench.create();
        addTearDown(session.dispose);
        final saved = bench.service.keyringFile.readAsBytesSync();
        await bench.service.changeSecret(
          session: session,
          secret: secretOf('a longer passphrase'),
          kind: SecretKind.passphrase,
          profile: cheap,
        );
        expect((await bench.service.lockState()).kind, SecretKind.passphrase);
        (await bench.service.unlock(secretOf('a longer passphrase'))).dispose();

        bench.service.keyringFile.writeAsBytesSync(saved);
        await expectLater(
          bench.service.unlock(secretOf('482913')),
          throwsA(isA<AttemptKeysLost>()),
        );
      },
    );

    test('a new recovery key replaces the old one', () async {
      final document = VaultDocument();
      final session = await bench.create(document: document);
      addTearDown(session.dispose);
      final next = RecoveryCode.generate();
      await bench.service.changeRecovery(
        session: session,
        document: document,
        code: next,
      );
      (await bench.service.unlockWithRecovery(next)).dispose();
      await expectLater(
        bench.service.unlockWithRecovery(bench.recovery),
        throwsA(isA<AuthenticationFailure>()),
      );
    });

    test('a device key opens the vault without the PIN', () async {
      final session = await bench.create();
      addTearDown(session.dispose);
      final sodium = SodiumContext.instance.sodium;
      final deviceKey = sodium.secureRandom(32);
      addTearDown(deviceKey.dispose);
      await bench.service.addBiometrics(
        session: session,
        deviceKey: deviceKey,
        wrapped: filledBytes(48),
        iv: filledBytes(12),
      );
      (await bench.service.unlockWithDeviceKey(deviceKey)).dispose();

      final other = sodium.secureRandom(32);
      addTearDown(other.dispose);
      await expectLater(
        bench.service.unlockWithDeviceKey(other),
        throwsA(isA<AuthenticationFailure>()),
      );
      await bench.service.removeBiometrics();
      await expectLater(
        bench.service.unlockWithDeviceKey(deviceKey),
        throwsA(isA<KeyUnavailable>()),
      );
    });
  });

  group('document', () {
    test('passwords stay sealed inside the opened document', () async {
      final document = VaultDocument();
      final session = await bench.create(document: document);
      addTearDown(session.dispose);
      document.entries.add(
        EntrySecrets.seal(
          session.keys,
          id: 'e1',
          draft: const EntryDraft(title: 'Bank', password: 'hunter2 and more'),
        ),
      );
      await bench.service.saveDocument(session, document);

      final loaded = await bench.service.loadDocument(session);
      expect(loaded.entries.single.title, 'Bank');
      expect(json.encode(loaded.toJson()), isNot(contains('hunter2')));
      expect(
        EntrySecrets.password(session.keys, loaded.entries.single),
        'hunter2 and more',
      );
    });

    test('a sealed password cannot be moved to another entry', () async {
      final session = await bench.create();
      addTearDown(session.dispose);
      final entry = EntrySecrets.seal(
        session.keys,
        id: 'e1',
        draft: const EntryDraft(title: 'Bank', password: 'hunter2'),
      );
      final moved = Entry.fromJson({...entry.toJson(), 'id': 'e2'});
      expect(
        () => EntrySecrets.password(session.keys, moved),
        throwsA(isA<AuthenticationFailure>()),
      );
    });

    test('nothing readable reaches the disk', () async {
      final document = VaultDocument();
      final session = await bench.create(document: document);
      addTearDown(session.dispose);
      document.entries.add(
        EntrySecrets.seal(
          session.keys,
          id: 'e1',
          draft: const EntryDraft(title: 'Findable title', password: 'hunter2'),
        ),
      );
      await bench.service.saveDocument(session, document);
      for (final file in bench.root.listSync().whereType<File>()) {
        final text = latin1.decode(file.readAsBytesSync());
        expect(text, isNot(contains('Findable')), reason: file.path);
        expect(text, isNot(contains('hunter2')), reason: file.path);
      }
    });

    test('a tampered vault file is refused', () async {
      final session = await bench.create();
      addTearDown(session.dispose);
      final bytes = bench.service.documentFile.readAsBytesSync();
      bytes[bytes.length - 20] ^= 1;
      bench.service.documentFile.writeAsBytesSync(bytes);
      await expectLater(
        bench.service.loadDocument(session),
        throwsA(isA<AuthenticationFailure>()),
      );
    });

    test('a disposed session gives up its keys', () async {
      final session = await bench.create();
      session.dispose();
      expect(() => session.keys, throwsA(isA<KeyUnavailable>()));
      expect(() => session.mediaRoot, throwsA(isA<KeyUnavailable>()));
    });
  });

  group('media', () {
    late VaultDocument document;
    late VaultSession session;

    setUp(() async {
      document = VaultDocument();
      session = await bench.create(document: document);
    });
    tearDown(() => session.dispose());

    Future<void> store(String id, String text) =>
        bench.service.storeMedia(session, id, Stream.value(bytesOf(text)));

    test('round-trips and is not readable on disk', () async {
      await store('m1', 'a private photo');
      expect(
        await bench.service.loadMedia(session, 'm1'),
        bytesOf('a private photo'),
      );
      final raw = File('${bench.service.mediaDirectory.path}/m1.vxm')
          .readAsBytesSync();
      expect(latin1.decode(raw), isNot(contains('private')));
    });

    test('opens with the vault until it has its own PIN', () async {
      await store('m1', 'x');
      final again = await bench.service.unlock(secretOf('482913'));
      addTearDown(again.dispose);
      final loaded = await bench.service.loadDocument(again);
      expect(again.mediaOpen, isFalse);
      bench.service.openMediaIfUnlocked(again, loaded);
      expect(await bench.service.loadMedia(again, 'm1'), bytesOf('x'));
    });

    test('with its own PIN, the vault alone does not open it', () async {
      await store('m1', 'x');
      await bench.service.setMediaPin(
        session: session,
        document: document,
        secret: secretOf('775533'),
        code: bench.recovery,
        profile: cheap,
      );
      session.closeMedia();
      bench.service.openMediaIfUnlocked(session, document);
      expect(session.mediaOpen, isFalse);

      await expectLater(
        bench.service.openMediaWithPin(
          session: session,
          document: document,
          secret: secretOf('111111'),
        ),
        throwsA(isA<WrongSecret>()),
      );
      await bench.service.openMediaWithPin(
        session: session,
        document: document,
        secret: secretOf('775533'),
      );
      expect(await bench.service.loadMedia(session, 'm1'), bytesOf('x'));
      expect(bench.service.mediaLock(document).attemptsLeft, 3);
    });

    test('the media PIN does not use up vault tries', () async {
      await bench.service.setMediaPin(
        session: session,
        document: document,
        secret: secretOf('775533'),
        code: bench.recovery,
        profile: cheap,
      );
      session.closeMedia();
      for (var i = 0; i < 2; i++) {
        await expectLater(
          bench.service.openMediaWithPin(
            session: session,
            document: document,
            secret: secretOf('111111'),
          ),
          throwsA(isA<WrongSecret>()),
        );
      }
      await expectLater(
        bench.service.openMediaWithPin(
          session: session,
          document: document,
          secret: secretOf('111111'),
        ),
        throwsA(isA<AttemptsExhausted>()),
      );
      expect((await bench.service.lockState()).attemptsLeft, 3);
      bench.service.openMediaWithRecovery(
        session: session,
        document: document,
        code: bench.recovery,
      );
      expect(session.mediaOpen, isTrue);
    });

    test('setting a media PIN needs the real recovery key', () async {
      await expectLater(
        bench.service.setMediaPin(
          session: session,
          document: document,
          secret: secretOf('775533'),
          code: RecoveryCode.generate(),
          profile: cheap,
        ),
        throwsA(isA<AuthenticationFailure>()),
      );
      expect(bench.service.mediaHasPin(document), isFalse);
    });

    test('sweeping removes only orphaned files', () async {
      await store('kept', 'x');
      await store('orphan', 'x');
      document.media.add(
        MediaItem(
          id: 'kept',
          kind: MediaKind.photo,
          name: '',
          mimeType: 'image/jpeg',
          size: 1,
          addedAt: DateTime(2026),
          hasThumbnail: false,
        ),
      );
      await bench.service.sweepMedia(document);
      expect(
        bench.service.mediaDirectory.listSync().map(
          (f) => f.uri.pathSegments.last,
        ),
        ['kept.vxm'],
      );
    });
  });

  test('refuses to overwrite an existing vault', () async {
    (await bench.create()).dispose();
    await expectLater(bench.create(), throwsStateError);
  });

  test('the entry key differs for every entry and field', () async {
    final keys = KeyHierarchy(KeyHierarchy.generateMasterKey());
    addTearDown(keys.dispose);
    final derived = [
      for (final name in ['a/password', 'a/notes', 'b/password'])
        keys.deriveEntryKey(name),
    ];
    expect(derived.map((k) => k.extractBytes().join()).toSet(), hasLength(3));
    for (final key in derived) {
      key.dispose();
    }
  });
}
