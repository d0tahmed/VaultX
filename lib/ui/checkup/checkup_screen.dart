import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/vault_document.dart';
import '../../services/checkup.dart';
import '../../services/leak_check.dart';
import '../../state/vault_controller.dart';
import '../messages.dart';
import '../passwords/entry_screen.dart';
import '../theme.dart';
import '../widgets/controls.dart';
import 'access_log_screen.dart';
import 'pin_chart.dart';

class CheckupScreen extends StatelessWidget {
  const CheckupScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final vault = context.watch<VaultController>();
    final checkup = vault.checkup;
    final p = context.palette;
    final total = checkup.checked.length;
    final bad = checkup.needingAttention;

    Widget row(Entry entry, {String? detail}) => PlateRow(
      title: entry.title,
      detail: detail ?? (entry.username.isEmpty ? null : entry.username),
      trailing: Icon(Icons.chevron_right_sharp, color: p.inkSoft),
      onTap: () => openEntry(context, entry),
    );

    return ReadingColumn(
      child: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          const ScreenTitle('Checkup'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: kGutter),
            child: Text(
              total == 0
                  ? 'Save a few logins and this page tells you which passwords '
                        'to change first.'
                  : bad == 0
                  ? 'No weak, reused or leaked passwords among your $total.'
                  : '$bad of $total passwords should be changed.',
              style: Face.body,
            ),
          ),
          if (total > 0) ...[
            const SizedBox(height: 20),
            PinChart(
              entries: checkup.checked,
              onOpen: (entry) => openEntry(context, entry),
            ),
          ],
          if (checkup.leaked.isNotEmpty) ...[
            const SectionLabel('Leaked'),
            const _Hint('Known to attackers. Change these first.'),
            PlateGroup(
              children: [
                for (final entry in checkup.leaked)
                  row(
                    entry,
                    detail: 'Seen ${entry.leaks} times in known leaks',
                  ),
              ],
            ),
          ],
          if (checkup.weak.isNotEmpty) ...[
            const SectionLabel('Weak'),
            const _Hint('Quick to guess for a computer.'),
            PlateGroup(
              children: [for (final entry in checkup.weak) row(entry)],
            ),
          ],
          for (final (index, group) in checkup.reused.indexed) ...[
            if (index == 0) const SectionLabel('Reused'),
            if (index == 0)
              const _Hint(
                'Each block below shares one password. A leak at one site opens '
                'the others.',
              )
            else
              const SizedBox(height: 12),
            PlateGroup(children: [for (final entry in group) row(entry)]),
          ],
          if (total > 0) ...[
            const SectionLabel('Known leaks'),
            _LeakPanel(checkup: checkup),
          ],
          const SectionLabel('Who opened the vault'),
          PlateGroup(
            children: [
              PlateRow(
                title: 'Access log',
                detail:
                    'Every unlock and every wrong PIN. Only you can read it, '
                    'from in here.',
                trailing: Icon(Icons.chevron_right_sharp, color: p.inkSoft),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const AccessLogScreen(),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static void openEntry(BuildContext context, Entry entry) => Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => EntryScreen(id: entry.id)));
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(kGutter, 0, kGutter, 12),
    child: Text(
      text,
      style: Face.body.copyWith(color: context.palette.inkSoft),
    ),
  );
}

class _LeakPanel extends StatefulWidget {
  const _LeakPanel({required this.checkup});
  final Checkup checkup;

  @override
  State<_LeakPanel> createState() => _LeakPanelState();
}

class _LeakPanelState extends State<_LeakPanel> {
  ({int done, int total})? _progress;

  Future<void> _check() async {
    final vault = context.read<VaultController>();
    final messenger = ScaffoldMessenger.of(context);
    if (!vault.document.leakChecksAllowed) {
      final sure = await askToConfirm(
        context,
        title: 'Check for leaks online?',
        text:
            'This is the only time VaultX uses the internet. For each password '
            'it sends five characters of a scrambled form (a SHA-1 hash) to '
            '${LeakCheck.host}, which hundreds of other passwords share. The '
            'comparison happens on your phone. The service does see your IP '
            'address.',
        confirm: 'Check',
      );
      if (!sure) return;
      await vault.allowLeakChecks(true);
    }
    try {
      await vault.checkLeaks((done, total) {
        if (mounted) setState(() => _progress = (done: done, total: total));
      });
      showNoticeOn(messenger, 'All passwords checked');
    } on Exception catch (e) {
      showNoticeOn(messenger, explain(e));
    } finally {
      if (mounted) setState(() => _progress = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final vault = context.watch<VaultController>();
    final open = widget.checkup.neverChecked;
    final total = widget.checkup.checked.length;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: kGutter),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            open == total
                ? 'Not checked yet. VaultX can compare your passwords with '
                      'published leaks without revealing them.'
                : open > 0
                ? '$open of $total not checked since they were last changed.'
                : 'All $total were compared with published leaks.',
            style: Face.body,
          ),
          const SizedBox(height: 14),
          if (_progress case (:final done, :final total)) ...[
            LinearProgressIndicator(value: done / total),
            const SizedBox(height: 8),
            Text('Checking ${done + 1} of $total', style: Face.small),
          ] else
            OutlinedButton(
              onPressed: _check,
              child: Text(open == total ? 'Check for leaks' : 'Check again'),
            ),
          if (vault.document.leakChecksAllowed && _progress == null)
            TextButton(
              onPressed: () => vault.allowLeakChecks(false),
              child: const Text('Stop using the internet'),
            ),
        ],
      ),
    );
  }
}
