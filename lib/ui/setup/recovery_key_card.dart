import 'package:flutter/material.dart';

import '../../crypto/recovery_code.dart';
import '../theme.dart';

/// The recovery key, set out to be copied onto paper group by group.
class RecoveryKeyCard extends StatelessWidget {
  const RecoveryKeyCard(this.code, {super.key});
  final RecoveryCode code;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      label: 'Recovery key',
      value: code.groups.map((group) => group.split('').join(' ')).join(', '),
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: p.dial,
          borderRadius: BorderRadius.circular(kRadius),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 12, 18),
          child: Wrap(
            spacing: 22,
            runSpacing: 12,
            children: [
              for (final (index, group) in code.groups.indexed)
                SizedBox(
                  width: 118,
                  child: Row(
                    children: [
                      SizedBox(
                        width: 22,
                        child: Text(
                          '${index + 1}',
                          style: Face.numeral.copyWith(color: p.index),
                        ),
                      ),
                      Text(
                        group,
                        style: Face.mono.copyWith(
                          color: p.onDial,
                          fontSize: 21,
                          height: 1.3,
                          letterSpacing: 1.5,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Asks for one group back, which nobody can answer without having the paper.
class RecoveryKeyCheck extends StatefulWidget {
  const RecoveryKeyCheck({
    super.key,
    required this.code,
    required this.group,
    required this.onRight,
  });

  final RecoveryCode code;

  /// Which of the groups to ask for, from 0.
  final int group;
  final VoidCallback onRight;

  @override
  State<RecoveryKeyCheck> createState() => _RecoveryKeyCheckState();
}

class _RecoveryKeyCheckState extends State<RecoveryKeyCheck> {
  final _typed = TextEditingController();
  bool _wrong = false;

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  void _check(String text) {
    final typed = text
        .toUpperCase()
        .replaceAll('O', '0')
        .replaceAll(RegExp('[IL]'), '1');
    final right = typed == widget.code.groups[widget.group];
    setState(() => _wrong = !right && typed.length == 4);
    if (right) {
      FocusScope.of(context).unfocus();
      widget.onRight();
    }
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _typed,
    autofocus: true,
    maxLength: 4,
    style: Face.mono.copyWith(fontSize: 24, letterSpacing: 4),
    textCapitalization: TextCapitalization.characters,
    autocorrect: false,
    enableSuggestions: false,
    enableIMEPersonalizedLearning: false,
    keyboardType: TextInputType.visiblePassword,
    onChanged: _check,
    decoration: InputDecoration(
      counterText: '',
      hintText: 'Group ${widget.group + 1}',
      errorText: _wrong
          ? 'That is not group ${widget.group + 1}. Compare it with your paper.'
          : null,
    ),
  );
}
