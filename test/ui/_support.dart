import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sodium/sodium_sumo.dart';
import 'package:vaultx/crypto/attempt_gate.dart';
import 'package:vaultx/crypto/kdf_profile.dart';
import 'package:vaultx/crypto/pin_lock.dart';
import 'package:vaultx/crypto/recovery_code.dart';
import 'package:vaultx/crypto/sodium_context.dart';
import 'package:vaultx/platform/device.dart';
import 'package:vaultx/services/entry_secrets.dart';
import 'package:vaultx/state/vault_controller.dart';
import 'package:vaultx/ui/app.dart';

/// A phone made of files in a temporary directory.
class FakePhone extends Device {
  FakePhone() : root = Directory.systemTemp.createTempSync('vaultx_ui');

  final Directory root;
  final InMemoryAttemptGate gate = InMemoryAttemptGate();
  int elapsedMs = 100000;
  bool hasBiometrics = false;
  BiometricFailure? biometricFailure;
  Uint8List? deviceKey;
  Set<Hazard> found = {};
  String? copied;
  int photosTaken = 0;
  List<PickedMedia> gallery = [];
  final Map<String, Uint8List> contents = {};

  Directory get vault => Directory('${root.path}/vault');

  @override
  Future<({String vault, String legacy})> paths() async =>
      (vault: vault.path, legacy: '${root.path}/legacy');

  @override
  Future<({int totalMemory, bool lowEnd, int sdk})> hardware() async =>
      (totalMemory: 4 << 30, lowEnd: false, sdk: 36);

  @override
  Future<Set<Hazard>> hazards() async => found;

  @override
  Future<({int boot, int elapsedMs})> now() async =>
      (boot: 1, elapsedMs: elapsedMs);

  @override
  Future<void> copySecret(String secret, Duration clearAfter) async =>
      copied = secret;

  @override
  Future<void> openUrl(String url) async {}

  @override
  Future<void> purgeLegacySecrets() async {}

  @override
  Future<GateStrength> strength() async => GateStrength.hardware;

  @override
  Future<void> provision(String alias, Uint8List key) =>
      gate.provision(alias, key);

  @override
  Future<Uint8List> spend(String alias, Uint8List message, int rounds) =>
      gate.spend(alias, message, rounds);

  @override
  Future<void> destroy(String alias) => gate.destroy(alias);

  @override
  Future<List<String>> aliases() => gate.aliases();

  @override
  Future<bool> biometricsReady() async => hasBiometrics;

  @override
  Future<({SecureKey key, Uint8List wrapped, Uint8List iv})>
  enrolBiometrics() async {
    final sodium = SodiumContext.instance.sodium;
    deviceKey = sodium.randombytes.buf(32);
    return (
      key: SecureKey.fromList(sodium, deviceKey!),
      wrapped: Uint8List(48),
      iv: Uint8List(12),
    );
  }

  @override
  Future<SecureKey> unlockBiometrics(Uint8List wrapped, Uint8List iv) async {
    if (biometricFailure case final failure?) throw failure;
    return SecureKey.fromList(SodiumContext.instance.sodium, deviceKey!);
  }

  @override
  Future<void> forgetBiometrics() async => deviceKey = null;

  @override
  Future<List<PickedMedia>> pickMedia() async => gallery;

  @override
  Stream<Uint8List> read(String uri) => Stream.value(contents[uri]!);

  @override
  Future<bool> requestCamera() async => true;

  @override
  Future<Uint8List?> takePhoto() async {
    photosTaken++;
    return Uint8List.fromList([1, 2, 3]);
  }

  void discard() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  }
}

const String testPin = '482913';

/// Runs [body] with the app on a fresh phone and locks up afterwards, so that
/// no timer outlives the test.
void phoneTest(
  String description,
  Future<void> Function(WidgetTester tester, Rig rig) body, {
  void Function(FakePhone phone)? prepare,
  bool withVault = true,
}) => testWidgets(description, (tester) async {
  final rig = await Rig.open(tester, prepare: prepare);
  await rig.launch();
  if (withVault) {
    await rig.createVault();
    // As if used before: a first launch would ask for a finger by itself.
    rig.vault.visit = 1;
    rig.vault.lock();
    await rig.settle();
  }
  await body(tester, rig);
  rig.vault.lock();
  await tester.pump(const Duration(seconds: 7));
});

/// The app on a [FakePhone]. Real files, real cryptography.
final class Rig {
  Rig._(this.tester, this.phone);

  final WidgetTester tester;
  final FakePhone phone;
  late VaultController vault;
  late RecoveryCode recovery;

  static Future<Rig> open(
    WidgetTester tester, {
    Size size = const Size(412, 915),
    void Function(FakePhone phone)? prepare,
  }) async {
    tester.view
      ..physicalSize = size * 2
      ..devicePixelRatio = 2
      ..padding = const FakeViewPadding(top: 72, bottom: 48)
      ..viewPadding = const FakeViewPadding(top: 72, bottom: 48);
    // Enough of Android's side for the lock's WebView to be laid out.
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform_views,
      (call) async => switch (call.method) {
        'create' => 1,
        'resize' => call.arguments,
        _ => null,
      },
    );
    final rig = Rig._(tester, FakePhone());
    prepare?.call(rig.phone);
    rig.vault = VaultController(
      device: rig.phone,
      fixedProfile: KdfProfile.interactive,
    );
    addTearDown(() {
      tester.view.reset();
      rig.vault.dispose();
      rig.phone.discard();
    });
    return rig;
  }

  /// Starts the app as a fresh process would.
  Future<void> launch() async {
    await tester.runAsync(vault.start);
    await tester.pumpWidget(
      RepaintBoundary(
        key: _shot,
        child: VaultApp(vault: vault),
      ),
    );
    await settle();
  }

  /// Makes a vault without going through the setup screens.
  Future<void> createVault({SecretKind kind = SecretKind.pin}) async {
    await tester.runAsync(() async {
      recovery = RecoveryCode.generate();
      await vault.createVault(secret: testPin, kind: kind, recovery: recovery);
    });
  }

  Future<void> addLogin(
    String title, {
    String username = '',
    String password = '',
    String website = '',
    String? folder,
  }) => tester.runAsync(
    () => vault.saveEntry(
      EntryDraft(
        title: title,
        username: username,
        password: password,
        website: website,
        folderId: folder,
      ),
    ),
  );

  /// Lets real files and key derivation finish, then the animations.
  ///
  /// Code started by a tap runs on the test's fake clock, while files are read
  /// in real time, so the two have to take turns.
  Future<void> settle() async {
    var quiet = 0;
    for (var round = 0; round < 400 && quiet < 12; round++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 3)),
      );
      await tester.pump(const Duration(milliseconds: 40));
      quiet = vault.working ? 0 : quiet + 1;
    }
    for (var frame = 0; frame < 12; frame++) {
      await tester.pump(const Duration(milliseconds: 80));
    }
  }

  /// Waits for something that takes real time, such as making the vault.
  Future<void> until(Finder finder) async {
    for (var round = 0; round < 60 && finder.evaluate().isEmpty; round++) {
      await settle();
    }
    expect(finder, findsWidgets);
  }

  /// Presses keys the way a finger does: they count on the way down.
  Future<void> type(String digits) async {
    for (final digit in digits.split('')) {
      await tester.tap(find.bySemanticsLabel(digit).last);
      await tester.pump(const Duration(milliseconds: 20));
    }
    await settle();
  }

  Future<void> tapText(String text) async {
    // Lists build only what is near the screen.
    for (var i = 0; i < 20 && find.text(text).evaluate().isEmpty; i++) {
      await tester.drag(find.byType(ListView).last, const Offset(0, -250));
      await tester.pump(const Duration(milliseconds: 100));
    }
    final target = find.text(text).last;
    await tester.ensureVisible(target);
    await tester.pump();
    await tester.tap(target);
    await settle();
  }

  static final _shot = GlobalKey();

  Future<Uint8List> picture() async {
    final boundary =
        _shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    return (await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      return data!.buffer.asUint8List();
    }))!;
  }
}

/// Loads the real fonts; tests otherwise draw boxes for letters.
Future<void> loadFonts() async {
  for (final (family, file) in const [
    ('Archivo', 'assets/fonts/Archivo.ttf'),
    ('B612Mono', 'assets/fonts/B612Mono-Regular.ttf'),
  ]) {
    await (FontLoader(family)..addFont(rootBundle.load(file))).load();
  }
  final icons = rootBundle.load('fonts/MaterialIcons-Regular.otf');
  await (FontLoader('MaterialIcons')..addFont(icons)).load();
}
