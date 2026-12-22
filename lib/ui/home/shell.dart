import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../state/vault_controller.dart';
import '../checkup/checkup_screen.dart';
import '../media/media_screen.dart';
import '../passwords/editor_screen.dart';
import '../passwords/passwords_screen.dart';
import '../settings/settings_screen.dart';
import '../theme.dart';
import '../widgets/step_scale.dart';

/// The four rooms of the vault and the bar that switches between them.
class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int _at = 0;
  final Set<int> _built = {0};

  static const List<({String label, IconData icon, Widget screen})> _rooms = [
    (label: 'Passwords', icon: Icons.key_sharp, screen: PasswordsScreen()),
    (label: 'Media', icon: Icons.photo_library_sharp, screen: MediaScreen()),
    (label: 'Checkup', icon: Icons.straighten_sharp, screen: CheckupScreen()),
    (label: 'Settings', icon: Icons.tune_sharp, screen: SettingsScreen()),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _reopenDraft());
  }

  /// Picks up an entry that was being written when the vault locked.
  void _reopenDraft() {
    final vault = context.read<VaultController>();
    final draft = vault.reopenedDraft;
    vault.reopenedDraft = null;
    if (draft == null || !mounted) return;
    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => EditorScreen.reopen(draft)));
  }

  void _show(int room) {
    if (room == _at) return;
    HapticFeedback.selectionClick();
    setState(() {
      _at = room;
      _built.add(room);
    });
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _at == 0,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _show(0);
    },
    child: Scaffold(
      body: SafeArea(
        bottom: false,
        child: Stack(
          fit: StackFit.expand,
          children: [
            for (final (index, room) in _rooms.indexed)
              // Rooms are built on first visit and then kept, so going back
              // finds the same scroll position.
              Offstage(
                offstage: index != _at,
                child: TickerMode(
                  enabled: index == _at,
                  child: _built.contains(index)
                      ? AnimatedOpacity(
                          opacity: index == _at ? 1 : 0,
                          duration: const Duration(milliseconds: 140),
                          child: room.screen,
                        )
                      : const SizedBox.shrink(),
                ),
              ),
          ],
        ),
      ),
      bottomNavigationBar: _RoomBar(at: _at, onChanged: _show),
    ),
  );
}

class _RoomBar extends StatelessWidget {
  const _RoomBar({required this.at, required this.onChanged});
  final int at;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    const rooms = _ShellState._rooms;
    return ColoredBox(
      color: p.ground,
      child: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 22),
            child: ColoredBox(
              color: p.plate,
              child: SafeArea(
                top: false,
                child: Row(
                  children: [
                    for (final (index, room) in rooms.indexed)
                      Expanded(
                        child: Semantics(
                          button: true,
                          selected: index == at,
                          child: InkResponse(
                            onTap: () => onChanged(index),
                            containedInkWell: true,
                            highlightShape: BoxShape.rectangle,
                            child: SizedBox(
                              height: 60,
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    room.icon,
                                    size: 23,
                                    color: index == at ? p.ink : p.inkSoft,
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    room.label,
                                    maxLines: 1,
                                    textScaler: MediaQuery.textScalerOf(context)
                                        .clamp(maxScaleFactor: 1.3),
                                    style: Face.label.copyWith(
                                      fontSize: 12.5,
                                      color: index == at ? p.ink : p.inkSoft,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: 23,
            child: IgnorePointer(
              child: LayoutBuilder(
                builder: (context, box) => ExcludeSemantics(
                  child: TweenAnimationBuilder(
                    tween: Tween<double>(end: at.toDouble()),
                    duration: context.reduceMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 380),
                    curve: Curves.easeOutBack,
                    builder: (context, value, _) => CustomPaint(
                      painter: IndexScalePainter(
                        at: value,
                        stops: rooms.length,
                        palette: p,
                        inset: box.maxWidth / rooms.length / 2,
                        overrun: true,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
