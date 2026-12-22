import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/vault_document.dart';
import '../../state/vault_controller.dart';
import '../messages.dart';
import '../theme.dart';
import '../widgets/controls.dart';

/// Makes a folder, or renames or removes [folder]. Returns the new one's id.
Future<String?> manageFolder(BuildContext context, Folder? folder) =>
    showPlate<String>(
      context,
      title: folder == null ? 'New folder' : 'Folder',
      builder: (_) => _FolderForm(folder: folder),
    );

class _FolderForm extends StatefulWidget {
  const _FolderForm({required this.folder});
  final Folder? folder;

  @override
  State<_FolderForm> createState() => _FolderFormState();
}

class _FolderFormState extends State<_FolderForm> {
  late final _name = TextEditingController(text: widget.folder?.name);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final vault = context.read<VaultController>();
    final navigator = Navigator.of(context);
    try {
      if (widget.folder case final folder?) {
        await vault.renameFolder(folder.id, _name.text);
        navigator.pop();
      } else {
        navigator.pop(await vault.addFolder(_name.text));
      }
    } on Exception catch (e) {
      if (mounted) showNotice(context, explain(e));
    }
  }

  Future<void> _delete() async {
    final vault = context.read<VaultController>();
    final navigator = Navigator.of(context);
    final sure = await askToConfirm(
      context,
      title: 'Remove "${widget.folder!.name}"?',
      text: 'The logins in it are kept and move out of the folder.',
      confirm: 'Remove',
    );
    if (!sure) return;
    await vault.deleteFolder(widget.folder!.id);
    navigator.pop();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(kGutter, 8, kGutter, 8),
    child: Column(
      children: [
        LabelledField(
          label: 'Name',
          controller: _name,
          autofocus: true,
          capitalization: TextCapitalization.sentences,
          action: TextInputAction.done,
          onChanged: (_) => setState(() {}),
          onSubmitted: (text) => text.trim().isEmpty ? null : _save(),
        ),
        const SizedBox(height: 16),
        WorkButton(
          label: widget.folder == null ? 'Make folder' : 'Rename',
          onPressed: _name.text.trim().isEmpty ? null : _save,
        ),
        if (widget.folder != null)
          TextButton(
            onPressed: _delete,
            style: ButtonStyle(
              foregroundColor: WidgetStatePropertyAll(context.palette.stop),
            ),
            child: const Text('Remove folder'),
          ),
      ],
    ),
  );
}
