import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../crypto/recovery_code.dart';
import '../../state/vault_controller.dart';
import '../messages.dart';
import '../setup/recovery_key_card.dart';
import '../theme.dart';
import '../widgets/controls.dart';

class NewRecoveryScreen extends StatefulWidget {
  const NewRecoveryScreen({super.key});

  @override
  State<NewRecoveryScreen> createState() => _NewRecoveryScreenState();
}

class _NewRecoveryScreenState extends State<NewRecoveryScreen> {
  final RecoveryCode _code = RecoveryCode.generate();
  final int _group = math.Random.secure().nextInt(RecoveryCode.groupCount);
  bool _checking = false;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _use() async {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    try {
      await context.read<VaultController>().changeRecovery(_code);
      showNoticeOn(messenger, 'The new recovery key is in use');
      navigator.pop();
    } on Exception catch (e) {
      showNoticeOn(messenger, explain(e));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(),
    body: SafeArea(
      child: ReadingColumn(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(kGutter, 4, kGutter, 32),
          children: [
            Text(
              _checking ? 'Check your paper' : 'New recovery key',
              style: Face.title,
            ),
            const SizedBox(height: 12),
            Text(
              _checking
                  ? 'Type group ${_group + 1} of the new key. The old one works '
                        'until you do.'
                  : 'Write it on paper and throw the old one away. It is shown '
                        'only now.',
              style: Face.body,
            ),
            const SizedBox(height: 24),
            if (_checking) ...[
              RecoveryKeyCheck(code: _code, group: _group, onRight: _use),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => setState(() => _checking = false),
                  child: const Text('Show the key again'),
                ),
              ),
            ] else ...[
              RecoveryKeyCard(_code),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: () => setState(() => _checking = true),
                child: const Text('I wrote it down'),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}
