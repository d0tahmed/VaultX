import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../services/preferences.dart';
import '../state/vault_controller.dart';
import 'home/shell.dart';
import 'lock/stage.dart';
import 'theme.dart';

class VaultApp extends StatelessWidget {
  const VaultApp({super.key, required this.vault});
  final VaultController vault;

  static final _light = buildTheme(Palette.light, Brightness.light);
  static final _dark = buildTheme(Palette.dark, Brightness.dark);

  @override
  Widget build(BuildContext context) => ChangeNotifierProvider.value(
    value: vault,
    child: Selector<VaultController, ThemeMode>(
      selector: (_, vault) => vault.phase == Phase.starting
          ? ThemeMode.system
          : switch (vault.preferences.appearance) {
              Appearance.system => ThemeMode.system,
              Appearance.light => ThemeMode.light,
              Appearance.dark => ThemeMode.dark,
            },
      builder: (context, mode, _) => MaterialApp(
        title: 'VaultX',
        debugShowCheckedModeBanner: false,
        theme: _light,
        darkTheme: _dark,
        themeMode: mode,
        home: const Shell(),
        builder: (context, child) => Listener(
          onPointerDown: (_) => vault.touched(),
          child: AnnotatedRegion<SystemUiOverlayStyle>(
            value: Theme.of(context).appBarTheme.systemOverlayStyle!,
            child: Stage(content: child!),
          ),
        ),
      ),
    ),
  );
}
