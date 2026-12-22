import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/backup.dart';
import '../../services/password_strength.dart';
import '../../state/vault_controller.dart';
import '../messages.dart';
import '../theme.dart';
import '../widgets/confirm_secret.dart';
import '../widgets/controls.dart';
import '../widgets/ruler.dart';

class BackupScreen extends StatefulWidget {
  const BackupScreen({super.key});

  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  final _phrase = TextEditingController();
  final _again = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _phrase.dispose();
    _again.dispose();
    super.dispose();
  }

  double get _strength => PasswordStrength.estimate(_phrase.text);

  Future<void> _save() async {
    if (_phrase.text != _again.text) {
      return setState(() => _error = 'The two do not match.');
    }
    final vault = context.read<VaultController>();
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final sure = await confirmSecret(
      context,
      why: 'A backup holds every password, so check that it is you.',
    );
    if (!sure || !mounted) return;
    setState(() => _busy = true);
    try {
      if (await vault.exportBackup(_phrase.text)) {
        showNoticeOn(messenger, 'Backup saved');
        navigator.pop();
        return;
      }
    } on Exception catch (e) {
      showNoticeOn(messenger, explain(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final strong = _strength >= Backup.minimumStrength;
    return Scaffold(
      appBar: AppBar(),
      body: SafeArea(
        child: ReadingColumn(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(kGutter, 4, kGutter, 32),
            children: [
              Text('Back up passwords', style: Face.title),
              const SizedBox(height: 12),
              Text(
                'The file opens on any phone with VaultX and this passphrase, '
                'so the passphrase is all that protects it. Use several '
                'unrelated words. Photos and videos are not included.',
                style: Face.body,
              ),
              const SizedBox(height: 24),
              SecretField(
                label: 'Passphrase for the backup',
                controller: _phrase,
                action: TextInputAction.next,
                onChanged: (_) => setState(() => _error = null),
              ),
              const SizedBox(height: 14),
              if (_phrase.text.isNotEmpty) ...[
                StrengthScale(magnitude: _strength),
                const SizedBox(height: 14),
              ],
              SecretField(
                label: 'The same again',
                controller: _again,
                error: _error,
                onChanged: (_) => setState(() => _error = null),
              ),
              const SizedBox(height: 20),
              WorkButton(
                label: 'Save backup',
                busy: _busy,
                onPressed: strong && _again.text.isNotEmpty ? _save : null,
              ),
              if (_phrase.text.isNotEmpty && !strong) ...[
                const SizedBox(height: 10),
                Text(
                  'Add another word. This one could be guessed from a copy of '
                  'the file.',
                  style: Face.small.copyWith(color: context.palette.inkSoft),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
