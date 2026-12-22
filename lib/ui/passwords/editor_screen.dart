import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../models/vault_document.dart';
import '../../services/entry_secrets.dart';
import '../../services/password_generator.dart';
import '../../services/password_strength.dart';
import '../../state/vault_controller.dart';
import '../messages.dart';
import '../theme.dart';
import '../widgets/controls.dart';
import '../widgets/ruler.dart';
import 'folders_sheet.dart';
import 'passwords_screen.dart';

class EditorScreen extends StatefulWidget {
  const EditorScreen({super.key, this.entry, this.folderId}) : draft = null;

  /// Continues an entry that was open when the vault locked.
  const EditorScreen.reopen(this.draft, {super.key})
    : entry = null,
      folderId = null;

  final Entry? entry;
  final String? folderId;
  final Map<String, Object?>? draft;

  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends State<EditorScreen> {
  late final VaultController _vault = context.read();
  late final String? _id = widget.entry?.id ?? widget.draft?['id'] as String?;

  final _title = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _website = TextEditingController();
  final _notes = TextEditingController();
  late final List<TextEditingController> _fields = [
    _title,
    _username,
    _password,
    _website,
    _notes,
  ];

  String? _folder;
  bool _shown = false;
  bool _making = false;
  bool _changed = false;
  bool _busy = false;
  bool _untitled = false;
  PasswordRecipe _recipe = const PasswordRecipe();

  @override
  void initState() {
    super.initState();
    final draft = widget.draft, entry = widget.entry;
    if (draft != null) {
      String text(String key) => draft[key] as String? ?? '';
      _title.text = text('title');
      _username.text = text('username');
      _password.text = text('password');
      _website.text = text('website');
      _notes.text = text('notes');
      _folder = draft['folder'] as String?;
      _changed = true;
    } else if (entry != null) {
      _title.text = entry.title;
      _username.text = entry.username;
      _password.text = _vault.password(entry);
      _website.text = entry.website;
      _notes.text = _vault.notes(entry);
      _folder = entry.folderId;
    } else {
      _folder = widget.folderId;
    }
    if (_changed) _vault.watchDraft(_draft);
    _before = _joined;
    for (final field in _fields) {
      field.addListener(_touched);
    }
  }

  @override
  void dispose() {
    _vault.watchDraft(null);
    for (final field in _fields) {
      field.dispose();
    }
    super.dispose();
  }

  String _before = '';
  String get _joined => _fields.map((field) => field.text).join('\u0000');

  void _touched() {
    _vault.touched();
    // Moving the cursor notifies too; only text counts as a change.
    final now = _joined;
    if (now == _before) return;
    _before = now;
    _mark();
  }

  void _mark() {
    if (!_changed) _vault.watchDraft(_draft);
    setState(() => _changed = true);
  }

  Map<String, Object?> _draft() => {
    'id': _id,
    'title': _title.text,
    'username': _username.text,
    'password': _password.text,
    'website': _website.text,
    'notes': _notes.text,
    'folder': _folder,
  };

  Future<void> _save() async {
    if (_title.text.trim().isEmpty) {
      return setState(() => _untitled = true);
    }
    setState(() => _busy = true);
    try {
      await _vault.saveEntry(
        EntryDraft(
          title: _title.text,
          username: _username.text,
          password: _password.text,
          website: _website.text,
          notes: _notes.text,
          folderId: _folder,
        ),
        id: _id,
      );
      if (!mounted) return;
      _vault.watchDraft(null);
      setState(() => _changed = false);
      Navigator.of(context).pop();
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showNotice(context, explain(e));
    }
  }

  void _make(PasswordRecipe recipe) {
    setState(() {
      _recipe = recipe;
      _making = true;
      _shown = true;
    });
    _password.text = recipe.generate();
  }

  Future<void> _leave() async {
    final navigator = Navigator.of(context);
    final sure = await askToConfirm(
      context,
      title: 'Discard changes?',
      text: 'What you typed here has not been saved.',
      confirm: 'Discard',
      destructive: true,
    );
    if (!sure || !mounted) return;
    setState(() => _changed = false);
    navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final folders = context.watch<VaultController>().document.folders;
    const gap = SizedBox(height: 20);
    return PopScope(
      canPop: !_changed,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_id == null ? 'New login' : 'Edit login'),
          actions: [
            FilledButton(
              onPressed: _busy ? null : _save,
              style: const ButtonStyle(
                minimumSize: WidgetStatePropertyAll(Size(72, 40)),
                padding: WidgetStatePropertyAll(
                  EdgeInsets.symmetric(horizontal: 18),
                ),
              ),
              child: const Text('Save'),
            ),
            const SizedBox(width: 12),
          ],
        ),
        body: SafeArea(
          child: ReadingColumn(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(kGutter, 16, kGutter, 40),
              children: [
                LabelledField(
                  label: 'Name',
                  controller: _title,
                  autofocus: _id == null && widget.draft == null,
                  capitalization: TextCapitalization.sentences,
                  error: _untitled && _title.text.trim().isEmpty
                      ? 'Give it a name to find it by.'
                      : null,
                ),
                gap,
                LabelledField(
                  label: 'Username or email',
                  controller: _username,
                  private: true,
                  keyboardType: TextInputType.emailAddress,
                ),
                gap,
                LabelledField(
                  label: 'Password',
                  controller: _password,
                  private: true,
                  obscure: !_shown,
                  style: _shown ? Face.mono : Face.body,
                  keyboardType: TextInputType.visiblePassword,
                  suffix: IconButton(
                    tooltip: _shown ? 'Hide password' : 'Show password',
                    icon: Icon(
                      _shown
                          ? Icons.visibility_off_sharp
                          : Icons.visibility_sharp,
                    ),
                    onPressed: () => setState(() => _shown = !_shown),
                  ),
                ),
                const SizedBox(height: 12),
                if (_password.text.isNotEmpty) ...[
                  StrengthScale(
                    magnitude: PasswordStrength.estimate(_password.text),
                  ),
                  const SizedBox(height: 12),
                ],
                AnimatedSize(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: _making
                      ? _Maker(
                          recipe: _recipe,
                          onChanged: _make,
                          onClose: () => setState(() => _making = false),
                        )
                      : OutlinedButton(
                          onPressed: () => _make(_recipe),
                          child: SizedBox(
                            width: double.infinity,
                            child: Text(
                              _password.text.isEmpty
                                  ? 'Make a password'
                                  : 'Make a new password',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ),
                ),
                gap,
                LabelledField(
                  label: 'Website',
                  controller: _website,
                  hint: 'example.org',
                  keyboardType: TextInputType.url,
                ),
                gap,
                LabelledField(
                  label: 'Notes',
                  controller: _notes,
                  lines: 3,
                  private: true,
                  helper: 'Encrypted like the password.',
                  keyboardType: TextInputType.multiline,
                  capitalization: TextCapitalization.sentences,
                ),
                gap,
                Text('Folder', style: Face.label),
                const SizedBox(height: 8),
                Wrap(
                  runSpacing: 8,
                  children: [
                    for (final folder in folders)
                      SizedBox(
                        height: 44,
                        child: LabelTab(
                          label: folder.name,
                          selected: folder.id == _folder,
                          onTap: () {
                            _folder = _folder == folder.id ? null : folder.id;
                            _mark();
                          },
                        ),
                      ),
                    TextButton.icon(
                      onPressed: () async {
                        final made = await manageFolder(context, null);
                        if (made == null || !mounted) return;
                        _folder = made;
                        _mark();
                      },
                      icon: const Icon(Icons.create_new_folder_sharp, size: 20),
                      label: const Text('New folder'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Tunes the generated password. Every change draws a new one.
class _Maker extends StatelessWidget {
  const _Maker({
    required this.recipe,
    required this.onChanged,
    required this.onClose,
  });

  final PasswordRecipe recipe;
  final ValueChanged<PasswordRecipe> onChanged;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Material(
      color: p.plate,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: p.line),
        borderRadius: BorderRadius.circular(kRadius),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: Row(
              children: [
                Expanded(child: Text('Length', style: Face.strong)),
                Text('${recipe.length} characters', style: Face.body),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: RulerPicker(
              label: 'Password length',
              value: recipe.length,
              min: PasswordRecipe.minLength,
              max: PasswordRecipe.maxLength,
              onChanged: (length) => onChanged(recipe.copyWith(length: length)),
            ),
          ),
          for (final (title, value, change) in [
            (
              'Capital letters',
              recipe.capitals,
              (bool on) => recipe.copyWith(capitals: on),
            ),
            ('Digits', recipe.digits, (bool on) => recipe.copyWith(digits: on)),
            (
              'Symbols',
              recipe.symbols,
              (bool on) => recipe.copyWith(symbols: on),
            ),
            (
              'Leave out lookalikes such as 0 and O',
              recipe.easyToRead,
              (bool on) => recipe.copyWith(easyToRead: on),
            ),
          ]) ...[
            const Seam(indent: kGutter),
            SwitchRow(
              title: title,
              value: value,
              onChanged: (on) => onChanged(change(on)),
            ),
          ],
          const Seam(),
          Row(
            children: [
              Expanded(
                child: TextButton(
                  onPressed: () {
                    HapticFeedback.selectionClick();
                    onChanged(recipe);
                  },
                  child: const Text('Another one'),
                ),
              ),
              Expanded(
                child: TextButton(
                  onPressed: onClose,
                  child: const Text('Use this'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
