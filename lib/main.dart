import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'platform/device.dart';
import 'state/vault_controller.dart';
import 'ui/app.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  LicenseRegistry.addLicense(() async* {
    // Flutter collects the licences of Dart packages itself, but not these.
    for (final name in const ['Archivo', 'B612Mono', 'libsodium', 'three.js']) {
      yield LicenseEntryWithLineBreaks([
        name,
      ], await rootBundle.loadString('assets/licenses/$name.txt'));
    }
  });
  final vault = VaultController(device: Device());
  runApp(VaultApp(vault: vault));
  vault.start();
}
