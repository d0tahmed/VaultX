import 'package:flutter_test/flutter_test.dart';
import 'package:vaultx/crypto/key_hierarchy.dart';

import '_support.dart';

void main() {
  setUpAll(initCrypto);

  test('every subkey is distinct', () {
    final hierarchy = KeyHierarchy(KeyHierarchy.generateMasterKey());
    addTearDown(hierarchy.dispose);

    final keys = [
      hierarchy.deriveVaultDataKey(),
      hierarchy.deriveMediaWrapKey(),
      hierarchy.deriveLogKeyPair().secretKey,
      hierarchy.deriveEntryKey('entry'),
    ];
    for (final key in keys) {
      addTearDown(key.dispose);
    }
    final materials = keys.map((k) => k.extractBytes().join(',')).toSet();
    expect(materials, hasLength(keys.length));
  });

  test('no subkey equals the master key', () {
    final master = KeyHierarchy.generateMasterKey();
    final hierarchy = KeyHierarchy(master);
    addTearDown(hierarchy.dispose);
    final vaultKey = hierarchy.deriveVaultDataKey();
    addTearDown(vaultKey.dispose);
    expect(vaultKey.extractBytes(), isNot(equals(master.extractBytes())));
  });

  test('derivation is deterministic for one master key', () {
    final hierarchy = KeyHierarchy(KeyHierarchy.generateMasterKey());
    addTearDown(hierarchy.dispose);
    final a = hierarchy.deriveVaultDataKey();
    final b = hierarchy.deriveVaultDataKey();
    addTearDown(a.dispose);
    addTearDown(b.dispose);
    expect(a.extractBytes(), b.extractBytes());
  });

  test('different master keys give different subkeys', () {
    final first = KeyHierarchy(KeyHierarchy.generateMasterKey());
    final second = KeyHierarchy(KeyHierarchy.generateMasterKey());
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    final a = first.deriveVaultDataKey();
    final b = second.deriveVaultDataKey();
    addTearDown(a.dispose);
    addTearDown(b.dispose);
    expect(a.extractBytes(), isNot(equals(b.extractBytes())));
  });

  group('named keys', () {
    test('are deterministic, distinct, and unlike their root', () {
      final root = KeyHierarchy.generateMasterKey();
      addTearDown(root.dispose);
      final a = KeyHierarchy.deriveNamed(root, 'file-a');
      final again = KeyHierarchy.deriveNamed(root, 'file-a');
      final b = KeyHierarchy.deriveNamed(root, 'file-b');
      for (final key in [a, again, b]) {
        addTearDown(key.dispose);
      }
      expect(a.extractBytes(), again.extractBytes());
      expect(a.extractBytes(), isNot(equals(b.extractBytes())));
      expect(a.extractBytes(), isNot(equals(root.extractBytes())));
    });
  });

  test('fingerprints match only for equal passwords in the same vault', () {
    final here = KeyHierarchy(KeyHierarchy.generateMasterKey());
    final there = KeyHierarchy(KeyHierarchy.generateMasterKey());
    addTearDown(here.dispose);
    addTearDown(there.dispose);
    final one = here.fingerprint(bytesOf('hunter2'));
    expect(here.fingerprint(bytesOf('hunter2')), one);
    expect(here.fingerprint(bytesOf('hunter3')), isNot(equals(one)));
    expect(there.fingerprint(bytesOf('hunter2')), isNot(equals(one)));
  });
}
