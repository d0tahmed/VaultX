import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vaultx/crypto/crypto_errors.dart';
import 'package:vaultx/crypto/key_hierarchy.dart';
import 'package:vaultx/models/vault_document.dart';
import 'package:vaultx/services/backup.dart';
import 'package:vaultx/services/entry_secrets.dart';

import '../crypto/_support.dart';
import '_support.dart';

void main() {
  setUpAll(initCrypto);

  late KeyHierarchy here, there;
  setUp(() {
    here = KeyHierarchy(KeyHierarchy.generateMasterKey());
    there = KeyHierarchy(KeyHierarchy.generateMasterKey());
  });
  tearDown(() {
    here.dispose();
    there.dispose();
  });

  final passphrase = secretOf('four plain words here');

  VaultDocument sample(KeyHierarchy keys) => VaultDocument(
    folders: [const Folder(id: 'f1', name: 'Work')],
    entries: [
      EntrySecrets.seal(
        keys,
        id: 'e1',
        draft: const EntryDraft(
          title: 'VPN',
          username: 'sam',
          password: 'hunter2',
          notes: 'ask IT',
          folderId: 'f1',
        ),
        now: DateTime(2026, 5),
      ),
    ],
  );

  Future<Uint8List> export(VaultDocument document) => Backup.seal(
    keys: here,
    document: document,
    passphrase: passphrase,
    profile: cheap,
  );

  test('opens on a phone with different keys', () async {
    final sealed = await export(sample(here));
    expect(latin1.decode(sealed), isNot(contains('hunter2')));
    final content = await Backup.open(file: sealed, passphrase: passphrase);
    final restored = VaultDocument();
    expect(Backup.merge(keys: there, document: restored, content: content), 1);
    final entry = restored.entries.single;
    expect(EntrySecrets.password(there, entry), 'hunter2');
    expect(EntrySecrets.notes(there, entry), 'ask IT');
    expect(entry.changedAt, DateTime(2026, 5));
    expect(restored.folders.single.name, 'Work');
  });

  test('refuses the wrong passphrase and foreign files', () async {
    final sealed = await export(sample(here));
    await expectLater(
      Backup.open(file: sealed, passphrase: secretOf('wrong')),
      throwsA(isA<AuthenticationFailure>()),
    );
    await expectLater(
      Backup.open(file: filledBytes(500), passphrase: passphrase),
      throwsA(isA<MalformedEnvelope>()),
    );
  });

  test('merging keeps whichever password is newer', () async {
    final sealed = await export(sample(here));
    final content = await Backup.open(file: sealed, passphrase: passphrase);
    final current = VaultDocument(
      entries: [
        EntrySecrets.seal(
          there,
          id: 'e1',
          draft: const EntryDraft(title: 'VPN', password: 'newer'),
          now: DateTime(2026, 6),
        ),
      ],
    );
    expect(Backup.merge(keys: there, document: current, content: content), 0);
    expect(EntrySecrets.password(there, current.entries.single), 'newer');
  });
}
