import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaultx/crypto/pin_lock.dart';
import 'package:vaultx/platform/device.dart';
import 'package:vaultx/state/vault_controller.dart';
import 'package:vaultx/ui/home/shell.dart';
import 'package:vaultx/ui/setup/recovery_key_card.dart';
import 'package:vaultx/ui/widgets/ruler.dart';
import 'package:vaultx/version.dart';

import '_support.dart';

/// The smallest PNG there is.
final Uint8List pixel = base64.decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGA'
  'WjR9awAAAABJRU5ErkJggg==',
);

void main() {
  setUpAll(loadFonts);

  phoneTest('a new vault is made from the first screen to the last', (
    tester,
    rig,
  ) async {
    await rig.tapText('Create a vault');

    // PINs everyone tries first are refused.
    await rig.type('123456');
    await rig.tapText('Continue');
    expect(find.textContaining('Digits in a row'), findsOneWidget);

    await rig.type('482913');
    await rig.tapText('Continue');
    await rig.type('482914');
    expect(find.textContaining('did not match'), findsOneWidget);
    await rig.type('482913');
    await rig.tapText('Continue');
    await rig.type('482913');

    final code = tester
        .widget<RecoveryKeyCard>(find.byType(RecoveryKeyCard))
        .code;
    await rig.tapText('I wrote it down');
    final check = tester.widget<RecoveryKeyCheck>(
      find.byType(RecoveryKeyCheck),
    );
    await tester.enterText(find.byType(TextField), 'ZZZZ');
    await rig.settle();
    expect(find.textContaining('That is not group'), findsOneWidget);
    expect(await rig.phone.gate.aliases(), isEmpty);

    await tester.enterText(find.byType(TextField), code.groups[check.group]);
    await rig.until(find.byType(Shell));
    expect(rig.vault.phase, Phase.open);
    expect(find.textContaining('Nothing here yet'), findsOneWidget);
  }, withVault: false);

  phoneTest('a login is written, read, copied, changed and deleted', (
    tester,
    rig,
  ) async {
    await rig.type(testPin);
    await rig.tapText('Add login');
    await rig.tapText('Save');
    expect(find.text('Give it a name to find it by.'), findsOneWidget);
    await tester.enterText(find.byType(TextField).at(0), 'Bookshop');
    await tester.enterText(find.byType(TextField).at(1), 'mira@example.org');
    await rig.tapText('Make a password');
    final made = tester
        .widget<TextField>(find.byType(TextField).at(2))
        .controller!
        .text;
    expect(made, hasLength(20));

    // Sliding the ruler changes the length and draws a new password.
    await tester.drag(find.byType(RulerPicker), const Offset(-130, 0));
    await rig.settle();
    final longer = tester
        .widget<TextField>(find.byType(TextField).at(2))
        .controller!
        .text;
    expect(longer.length, greaterThan(24));
    await rig.tapText('Save');
    expect(find.text('Bookshop'), findsOneWidget);

    await tester.tap(find.byTooltip('Copy password for Bookshop'));
    await rig.settle();
    expect(rig.phone.copied, longer);

    // On disk there is neither the name nor the password.
    final file = File('${rig.phone.vault.path}/vault.vxe').readAsBytesSync();
    final text = latin1.decode(file);
    expect(text, isNot(contains('Bookshop')));
    expect(text, isNot(contains(longer)));

    await rig.tapText('Bookshop');
    expect(find.text(longer), findsNothing);
    await tester.tap(find.byTooltip('Show password'));
    await rig.settle();
    expect(find.text(longer), findsOneWidget);
    await tester.tap(find.byTooltip('Delete'));
    await rig.settle();
    await rig.tapText('Delete');
    await rig.settle();
    expect(rig.vault.document.entries, isEmpty);
    await rig.tapText('Undo');
    expect(rig.vault.document.entries.single.title, 'Bookshop');
  });

  phoneTest('leaving the editor with changes asks first', (tester, rig) async {
    await rig.type(testPin);
    await rig.tapText('Add login');
    await tester.enterText(find.byType(TextField).first, 'Half');
    await rig.settle();
    await tester.tap(find.byTooltip('Close'));
    await rig.settle();
    expect(find.text('Discard changes?'), findsOneWidget);
    await rig.tapText('Cancel');
    expect(find.text('Half'), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await rig.settle();
    await rig.tapText('Discard');
    expect(find.text('New login'), findsNothing);
  });

  phoneTest('search and folders narrow the list', (tester, rig) async {
    await rig.type(testPin);
    final work = await tester.runAsync(() => rig.vault.addFolder('Work'));
    await rig.addLogin('Payroll', username: 'mk', folder: work);
    await rig.addLogin('Bookshop', username: 'mira@example.org');
    await rig.settle();
    await rig.tapText('Work');
    expect(find.text('Payroll'), findsOneWidget);
    expect(find.text('Bookshop'), findsNothing);
    await rig.tapText('All');
    await tester.enterText(find.byType(TextField), 'MIRA book');
    await rig.settle();
    expect(find.text('Bookshop'), findsOneWidget);
    expect(find.text('Payroll'), findsNothing);
  });

  phoneTest('the checkup names weak and reused passwords', (tester, rig) async {
    await rig.type(testPin);
    await rig.addLogin('Router', password: 'admin123');
    await rig.addLogin('Cinema', password: 'cinema-Popcorn-44');
    await rig.addLogin('Library', password: 'cinema-Popcorn-44');
    await rig.addLogin('Mail', password: 'velvet-orbit-lantern-quarry');
    await rig.settle();
    await rig.tapText('Checkup');
    expect(find.text('3 of 4 passwords should be changed.'), findsOneWidget);
    // Nothing goes online before it is agreed to.
    await rig.tapText('Check for leaks');
    expect(find.text('Check for leaks online?'), findsOneWidget);
    await rig.tapText('Cancel');
    expect(rig.vault.document.leakChecksAllowed, isFalse);
  });

  phoneTest(
    'media is encrypted on the way in and shown from memory',
    (tester, rig) async {
      await rig.type(testPin);
      await rig.tapText('Media');
      await rig.tapText('Add media');
      await rig.settle();
      expect(rig.vault.document.media, hasLength(1));
      expect(find.textContaining('Encrypted 1 file'), findsOneWidget);
      final files = Directory('${rig.phone.vault.path}/media')
          .listSync()
          .cast<File>();
      expect(files, hasLength(2));
      for (final file in files) {
        expect(latin1.decode(file.readAsBytesSync()), isNot(contains('IHDR')));
      }
      final item = rig.vault.document.media.single;
      final bytes = await tester.runAsync(() => rig.vault.photo(item));
      expect(bytes, pixel);

      // Long press selects, delete removes the files as well.
      await tester.longPress(find.bySemanticsLabel(RegExp('Photo added')));
      await rig.settle();
      expect(find.text('1 selected'), findsOneWidget);
      await tester.tap(find.byTooltip('Delete'));
      await rig.settle();
      await rig.tapText('Delete');
      await rig.settle();
      expect(rig.vault.document.media, isEmpty);
      expect(Directory('${rig.phone.vault.path}/media').listSync(), isEmpty);
    },
    prepare: (phone) {
      phone.contents['content://photo/1'] = pixel;
      phone.gallery = [
        PickedMedia(
          uri: 'content://photo/1',
          name: 'beach.png',
          mimeType: 'image/png',
          thumbnail: pixel,
          durationMs: null,
        ),
      ];
    },
  );

  phoneTest('media can have a PIN of its own', (tester, rig) async {
    await rig.type(testPin);
    await tester.runAsync(
      () => rig.vault.setMediaPin('739164', rig.recovery.formatted),
    );
    rig.vault.lock();
    await rig.settle();
    await rig.type(testPin);
    await rig.tapText('Media');
    expect(find.text('Enter the media PIN'), findsOneWidget);
    await rig.type('739165');
    await rig.until(find.text('Wrong PIN. 7 tries left.'));
    await rig.type('739164');
    await rig.until(find.text('Add media'));
    expect(rig.vault.mediaOpen, isTrue);
  });

  phoneTest('a new PIN replaces the old one', (tester, rig) async {
    await rig.type(testPin);
    await tester.runAsync(() async {
      await rig.vault.changeSecret(
        'four quiet river stones',
        SecretKind.passphrase,
      );
    });
    rig.vault.lock();
    await rig.settle();
    expect(find.text('Enter your passphrase'), findsOneWidget);
    expect(
      await tester.runAsync(() => rig.vault.unlock(testPin)),
      UnlockResult.wrong,
    );
    await tester.enterText(find.byType(TextField), 'four quiet river stones');
    await rig.settle();
    await rig.tapText('Unlock');
    await rig.settle();
    expect(rig.vault.phase, Phase.open);
  });

  phoneTest('a failed save leaves the screen as the disk is', (
    tester,
    rig,
  ) async {
    await rig.type(testPin);
    await rig.addLogin('Bookshop');
    // A directory in the way of the temporary file makes writing fail.
    final blocker = Directory('${rig.phone.vault.path}/vault.vxe.tmp')
      ..createSync();
    Object? failure;
    await tester.runAsync(() async {
      try {
        await rig.vault.deleteEntry(rig.vault.document.entries.single.id);
      } on FileSystemException catch (e) {
        failure = e;
      }
    });
    blocker.deleteSync();
    expect(failure, isNotNull);
    expect(rig.vault.document.entries, hasLength(1));
  });

  group('small and awkward screens', () {
    for (final (name, size, scale) in const [
      ('a small phone with large text', Size(320, 568), 1.5),
      ('a phone on its side', Size(780, 360), 1.0),
      ('a tablet', Size(1000, 1300), 1.0),
    ]) {
      testWidgets(name, (tester) async {
        final rig = await Rig.open(
          tester,
          size: size,
          prepare: (phone) => phone.hasBiometrics = true,
        );
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await rig.launch();
        await rig.tapText('Create a vault');
        await rig.createVault();
        rig.vault.visit = 1;
        rig.vault.lock();
        await rig.settle();
        await rig.type('111112');
        await rig.type(testPin);
        await rig.addLogin(
          'A login with a rather long name that will not fit',
          username: 'someone.with.a.long.address@mail.example.org',
          password: 'sunshine1',
        );
        await rig.settle();
        for (final room in ['Media', 'Checkup', 'Settings', 'Passwords']) {
          await tester.tap(find.text(room).last);
          await rig.settle();
        }
        await rig.tapText('A login with a rather long name that will not fit');
        await tester.tap(find.byTooltip('Edit'));
        await rig.settle();
        await rig.tapText('Make a new password');
        // Overflowing or clipped layouts throw, which fails the test.
        expect(tester.takeException(), isNull);
        rig.vault.lock();
        await tester.pump(const Duration(seconds: 7));
      });
    }
  });

  test('the version shown in the app is the one being built', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('version: $appVersion+'));
  });
}
