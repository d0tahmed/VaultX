import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/access_log.dart';
import '../../state/vault_controller.dart';
import '../messages.dart';
import '../theme.dart';
import '../widgets/controls.dart';

class AccessLogScreen extends StatefulWidget {
  const AccessLogScreen({super.key});

  @override
  State<AccessLogScreen> createState() => _AccessLogScreenState();
}

class _AccessLogScreenState extends State<AccessLogScreen> {
  late Future<List<AccessRecord>> _records = context
      .read<VaultController>()
      .accessRecords();

  Future<void> _clear() async {
    final vault = context.read<VaultController>();
    final sure = await askToConfirm(
      context,
      title: 'Clear the log?',
      text: 'All records and photos in it are erased.',
      confirm: 'Clear',
      destructive: true,
    );
    if (!sure) return;
    await vault.clearAccessLog();
    if (mounted) setState(() => _records = vault.accessRecords());
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Access log'),
      actions: [
        IconButton(
          tooltip: 'Clear the log',
          icon: const Icon(Icons.delete_sharp),
          onPressed: _clear,
        ),
        const SizedBox(width: 8),
      ],
    ),
    body: SafeArea(
      child: ReadingColumn(
        child: FutureBuilder(
          future: _records,
          builder: (context, snapshot) {
            final records = snapshot.data;
            if (records == null) return const SizedBox.shrink();
            if (records.isEmpty) {
              return Padding(
                padding: const EdgeInsets.all(kGutter),
                child: Text('Nothing recorded yet.', style: Face.body),
              );
            }
            return ListView.separated(
              padding: const EdgeInsets.symmetric(vertical: 8),
              itemCount: records.length,
              separatorBuilder: (_, _) => const Seam(indent: kGutter),
              itemBuilder: (context, index) => _RecordRow(records[index]),
            );
          },
        ),
      ),
    ),
  );
}

class _RecordRow extends StatelessWidget {
  const _RecordRow(this.record);
  final AccessRecord record;

  @override
  Widget build(BuildContext context) {
    final wrong = record.kind == AccessKind.wrongPin;
    final photo = record.photo;
    final time = TimeOfDay.fromDateTime(record.at).format(context);
    final when = '${day(record.at)} at $time';
    return PlateRow(
      title: switch (record.kind) {
        AccessKind.openedWithPin => 'Opened with PIN',
        AccessKind.openedWithBiometrics => 'Opened with fingerprint or face',
        AccessKind.openedWithRecovery => 'Opened with recovery key',
        AccessKind.wrongPin => 'Wrong PIN',
      },
      color: wrong ? context.palette.stop : null,
      detail: '${when[0].toUpperCase()}${when.substring(1)}',
      onTap: photo == null
          ? null
          : () => showDialog<void>(
              context: context,
              builder: (context) => Dialog(
                clipBehavior: Clip.antiAlias,
                child: InteractiveViewer(child: Image.memory(photo)),
              ),
            ),
      trailing: photo == null
          ? null
          : ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: Image.memory(
                photo,
                width: 48,
                height: 48,
                cacheWidth: 144,
                fit: BoxFit.cover,
                semanticLabel: 'Photo taken at that moment',
                errorBuilder: (_, _, _) => const Icon(Icons.broken_image_sharp),
              ),
            ),
    );
  }
}
