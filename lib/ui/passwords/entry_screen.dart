import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/vault_document.dart';
import '../../state/vault_controller.dart';
import '../messages.dart';
import '../theme.dart';
import '../widgets/controls.dart';
import '../widgets/rolling_text.dart';
import '../widgets/ruler.dart';
import 'editor_screen.dart';
import 'passwords_screen.dart';

class EntryScreen extends StatefulWidget {
  const EntryScreen({super.key, required this.id});
  final String id;

  @override
  State<EntryScreen> createState() => _EntryScreenState();
}

class _EntryScreenState extends State<EntryScreen> {
  bool _shown = false;

  Future<void> _delete(VaultController vault, Entry entry) async {
    final sure = await askToConfirm(
      context,
      title: 'Delete "${entry.title}"?',
      text: 'It is removed from this phone. Backups you made keep their copy.',
      confirm: 'Delete',
      destructive: true,
    );
    if (!sure || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    Navigator.of(context).pop();
    try {
      await vault.deleteEntry(entry.id);
    } on Exception catch (e) {
      return showNoticeOn(messenger, explain(e));
    }
    showNoticeOn(
      messenger,
      'Deleted ${entry.title}',
      action: 'Undo',
      onAction: () => vault.restoreEntry(entry),
    );
  }

  static Uri? _link(String website) {
    if (website.isEmpty) return null;
    final uri = Uri.tryParse(
      website.contains('://') ? website : 'https://$website',
    );
    return uri != null &&
            (uri.isScheme('https') || uri.isScheme('http')) &&
            uri.host.contains('.')
        ? uri
        : null;
  }

  @override
  Widget build(BuildContext context) {
    final vault = context.watch<VaultController>();
    final entry = vault.entry(widget.id);
    if (entry == null) return const Scaffold(body: SizedBox.shrink());
    final p = context.palette;
    final link = _link(entry.website);
    final leaks = entry.leaks ?? 0;
    final folder = vault.document.folders
        .where((folder) => folder.id == entry.folderId)
        .firstOrNull;
    final notes = entry.hasNotes ? vault.notes(entry) : '';

    return Scaffold(
      appBar: AppBar(
        actions: [
          IconButton(
            tooltip: 'Edit',
            icon: const Icon(Icons.edit_sharp),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                fullscreenDialog: true,
                builder: (_) => EditorScreen(entry: entry),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Delete',
            icon: const Icon(Icons.delete_sharp),
            onPressed: () => _delete(vault, entry),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: ReadingColumn(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 32),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(kGutter, 4, kGutter, 20),
                child: Text(entry.title, style: Face.title),
              ),
              if (leaks > 0) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(kGutter, 0, kGutter, 20),
                  child: Remark(
                    'This password appears ${_times(leaks)} in known leaks. '
                    'Change it on the website, then here.',
                    color: p.stop,
                  ),
                ),
              ] else if (vault.checkup.isReused(entry)) ...[
                const Padding(
                  padding: EdgeInsets.fromLTRB(kGutter, 0, kGutter, 20),
                  child: Remark(
                    'Another login uses the same password. If one site leaks '
                    'it, both are open.',
                  ),
                ),
              ],
              PlateGroup(
                children: [
                  if (entry.username.isNotEmpty)
                    _Fact(
                      label: 'Username',
                      trailing: [
                        CopyButton(
                          tooltip: 'Copy username',
                          value: () => entry.username,
                        ),
                      ],
                      child: Text(entry.username, style: Face.body),
                    ),
                  if (entry.hasPassword)
                    _Fact(
                      label: 'Password',
                      trailing: [
                        IconButton(
                          tooltip: _shown ? 'Hide password' : 'Show password',
                          icon: Icon(
                            _shown
                                ? Icons.visibility_off_sharp
                                : Icons.visibility_sharp,
                          ),
                          onPressed: () => setState(() => _shown = !_shown),
                        ),
                        CopyButton(
                          tooltip: 'Copy password',
                          value: () => vault.password(entry),
                        ),
                      ],
                      child: RollingText(
                        // Decrypted only while it is on screen.
                        text: _shown ? vault.password(entry) : '',
                        shown: _shown,
                      ),
                    ),
                  if (entry.website.isNotEmpty)
                    _Fact(
                      label: 'Website',
                      trailing: [
                        if (link != null)
                          IconButton(
                            tooltip: 'Open website',
                            icon: const Icon(Icons.open_in_new_sharp),
                            onPressed: () => vault.device.openUrl('$link'),
                          ),
                      ],
                      child: Text(entry.website, style: Face.body),
                    ),
                  if (notes.isNotEmpty)
                    _Fact(
                      label: 'Notes',
                      child: SelectableText(notes, style: Face.body),
                    ),
                ],
              ),
              if (entry.hasPassword)
                Padding(
                  padding: const EdgeInsets.fromLTRB(kGutter, 24, kGutter, 0),
                  child: StrengthScale(magnitude: entry.strength),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(kGutter, 24, kGutter, 0),
                child: Text(
                  [
                    if (folder != null) 'In ${folder.name}.',
                    'Added ${day(entry.createdAt)}.',
                    if (entry.hasPassword)
                      'Password last changed ${day(entry.changedAt)}.',
                    if (entry.leaksCheckedAt case final at? when leaks == 0)
                      'Not found in known leaks ${day(at)}.',
                  ].join(' '),
                  style: Face.small.copyWith(color: p.inkSoft),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _times(int count) => count == 1
      ? 'once'
      : count > 1000000
      ? '${(count / 1000000).round()} million times'
      : '$count times';
}

class _Fact extends StatelessWidget {
  const _Fact({
    required this.label,
    required this.child,
    this.trailing = const [],
  });

  final String label;
  final Widget child;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(kGutter, 12, 8, 12),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: Face.small.copyWith(color: context.palette.inkSoft),
              ),
              const SizedBox(height: 3),
              child,
            ],
          ),
        ),
        ...trailing,
      ],
    ),
  );
}
