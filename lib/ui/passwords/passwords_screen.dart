import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../models/vault_document.dart';
import '../../services/password_strength.dart';
import '../../state/vault_controller.dart';
import '../theme.dart';
import '../widgets/controls.dart';
import 'editor_screen.dart';
import 'entry_screen.dart';
import 'folders_sheet.dart';

class PasswordsScreen extends StatefulWidget {
  const PasswordsScreen({super.key});

  @override
  State<PasswordsScreen> createState() => _PasswordsScreenState();
}

class _PasswordsScreenState extends State<PasswordsScreen> {
  final _search = TextEditingController();
  String? _folder;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<Entry> _matching(VaultDocument document) {
    final words = _search.text.toLowerCase().split(' ')
      ..removeWhere((word) => word.isEmpty);
    return [
      for (final entry in document.entries)
        if (_folder == null || entry.folderId == _folder)
          if (words.every(
            '${entry.title}\n${entry.username}\n${entry.website}'
                .toLowerCase()
                .contains,
          ))
            entry,
    ]..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
  }

  void _add() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => EditorScreen(folderId: _folder),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final vault = context.watch<VaultController>();
    final document = vault.document;
    if (!document.folders.any((folder) => folder.id == _folder)) _folder = null;
    final entries = _matching(document);
    final nothingYet = document.entries.isEmpty;

    return Stack(
      children: [
        ReadingColumn(
          child: CustomScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: [
              SliverToBoxAdapter(
                child: ScreenTitle(
                  'Passwords',
                  trailing: [
                    IconButton(
                      tooltip: 'Lock now',
                      icon: const Icon(Icons.lock_sharp),
                      onPressed: vault.lock,
                    ),
                  ],
                ),
              ),
              if (!nothingYet) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: kGutter),
                    child: _SearchField(
                      controller: _search,
                      count: document.entries.length,
                      onChanged: () => setState(() {}),
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: _FolderTabs(
                    folders: document.folders,
                    selected: _folder,
                    onSelected: (id) => setState(() => _folder = id),
                  ),
                ),
              ],
              if (entries.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      kGutter,
                      24,
                      kGutter,
                      120,
                    ),
                    child: Text(
                      nothingYet
                          ? 'Nothing here yet. Add a login, or bring in a '
                                'backup from Settings.'
                          : _search.text.isEmpty
                          ? 'This folder is empty.'
                          : 'Nothing matches "${_search.text}".',
                      style: Face.body,
                    ),
                  ),
                )
              else ...[
                SliverList.builder(
                  itemCount: entries.length,
                  itemBuilder: (context, index) => _EntryRow(
                    entry: entries[index],
                    letter:
                        index == 0 ||
                            _initial(entries[index]) !=
                                _initial(entries[index - 1])
                        ? _initial(entries[index])
                        : null,
                    last: index == entries.length - 1,
                    vault: vault,
                  ),
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 110)),
              ],
            ],
          ),
        ),
        Positioned(
          right: kGutter,
          bottom: 14,
          child: FilledButton.icon(
            onPressed: _add,
            icon: const Icon(Icons.add_sharp),
            label: const Text('Add login'),
          ),
        ),
      ],
    );
  }

  static String _initial(Entry entry) {
    final first = entry.title.isEmpty
        ? '#'
        : entry.title.characters.first.toUpperCase();
    return RegExp(r'\p{L}', unicode: true).hasMatch(first) ? first : '#';
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.controller,
    required this.count,
    required this.onChanged,
  });

  final TextEditingController controller;
  final int count;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    onChanged: (_) => onChanged(),
    autocorrect: false,
    enableSuggestions: false,
    enableIMEPersonalizedLearning: false,
    textInputAction: TextInputAction.search,
    decoration: InputDecoration(
      hintText: 'Search $count ${count == 1 ? 'login' : 'logins'}',
      prefixIcon: const Icon(Icons.search_sharp),
      suffixIcon: controller.text.isEmpty
          ? null
          : IconButton(
              tooltip: 'Clear',
              icon: const Icon(Icons.close_sharp),
              onPressed: () {
                controller.clear();
                onChanged();
              },
            ),
    ),
  );
}

/// Folders as the label holders on drawer fronts.
class _FolderTabs extends StatelessWidget {
  const _FolderTabs({
    required this.folders,
    required this.selected,
    required this.onSelected,
  });

  final List<Folder> folders;
  final String? selected;
  final ValueChanged<String?> onSelected;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 64,
    child: ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: kGutter, vertical: 12),
      children: [
        if (folders.isNotEmpty) ...[
          LabelTab(
            label: 'All',
            selected: selected == null,
            onTap: () => onSelected(null),
          ),
          for (final folder in folders)
            LabelTab(
              label: folder.name,
              selected: folder.id == selected,
              onTap: () => onSelected(folder.id),
              onLongPress: () => manageFolder(context, folder),
            ),
        ],
        TextButton.icon(
          onPressed: () => manageFolder(context, null),
          icon: const Icon(Icons.create_new_folder_sharp, size: 20),
          label: const Text('New folder'),
          style: const ButtonStyle(
            padding: WidgetStatePropertyAll(
              EdgeInsets.symmetric(horizontal: 10),
            ),
          ),
        ),
      ],
    ),
  );
}

class LabelTab extends StatelessWidget {
  const LabelTab({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.onLongPress,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Semantics(
        selected: selected,
        button: true,
        child: Material(
          color: selected ? p.dial : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(kRadius),
            side: BorderSide(color: selected ? p.dial : p.line),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            onLongPress: onLongPress,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Center(
                widthFactor: 1,
                child: Text(
                  label,
                  style: Face.label.copyWith(
                    color: selected ? p.onDial : p.ink,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EntryRow extends StatelessWidget {
  const _EntryRow({
    required this.entry,
    required this.letter,
    required this.last,
    required this.vault,
  });

  final Entry entry;

  /// Shown in the margin on the first entry of each letter.
  final String? letter;
  final bool last;
  final VaultController vault;

  static const double _margin = 56;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final problem = (entry.leaks ?? 0) > 0
        ? 'Leaked'
        : entry.hasPassword && entry.strength < PasswordStrength.weakBelow
        ? 'Weak'
        : vault.checkup.isReused(entry)
        ? 'Reused'
        : null;
    return Column(
      children: [
        if (letter != null) const Seam() else const Seam(indent: _margin),
        InkWell(
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => EntryScreen(id: entry.id)),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 68),
            child: Row(
              children: [
                SizedBox(
                  width: _margin,
                  child: Center(
                    child: ExcludeSemantics(
                      child: Text(
                        letter ?? '',
                        style: Face.heading.copyWith(fontSize: 20),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          entry.title.isEmpty ? 'Untitled' : entry.title,
                          style: Face.strong,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (entry.username.isNotEmpty || problem != null)
                          Text.rich(
                            TextSpan(
                              children: [
                                if (problem != null)
                                  TextSpan(
                                    text: entry.username.isEmpty
                                        ? problem
                                        : '$problem  ',
                                    style: Face.label.copyWith(
                                      fontSize: 13.5,
                                      color: p.stop,
                                    ),
                                  ),
                                TextSpan(text: entry.username),
                              ],
                            ),
                            style: Face.small.copyWith(color: p.inkSoft),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                      ],
                    ),
                  ),
                ),
                if (entry.hasPassword)
                  CopyButton(
                    tooltip: 'Copy password for ${entry.title}',
                    value: () => vault.password(entry),
                  ),
                const SizedBox(width: 8),
              ],
            ),
          ),
        ),
        if (last) const Seam(),
      ],
    );
  }
}

/// Copies, and shows a tick for a moment so nobody taps twice to be sure.
class CopyButton extends StatefulWidget {
  const CopyButton({super.key, required this.tooltip, required this.value});
  final String tooltip;
  final String Function() value;

  @override
  State<CopyButton> createState() => _CopyButtonState();
}

class _CopyButtonState extends State<CopyButton> {
  bool _done = false;

  Future<void> _copy() async {
    HapticFeedback.mediumImpact();
    await context.read<VaultController>().copy(widget.value());
    if (!mounted) return;
    setState(() => _done = true);
    await Future<void>.delayed(const Duration(milliseconds: 1600));
    if (mounted) setState(() => _done = false);
  }

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: widget.tooltip,
    onPressed: _copy,
    icon: AnimatedSwitcher(
      duration: const Duration(milliseconds: 120),
      child: Icon(
        _done ? Icons.check_sharp : Icons.content_copy_sharp,
        key: ValueKey(_done),
        size: 22,
        color: _done ? context.palette.go : context.palette.ink,
        semanticLabel: _done ? 'Copied' : null,
      ),
    ),
  );
}
