import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme.dart';

export 'two_part.dart';

/// Hairline between rows, like the gap between two drawer fronts.
class Seam extends StatelessWidget {
  const Seam({super.key, this.indent = 0});
  final double indent;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(left: indent),
    child: SizedBox(
      height: 1,
      width: double.infinity,
      child: ColoredBox(color: context.palette.line),
    ),
  );
}

/// The large title at the top of each main screen.
class ScreenTitle extends StatelessWidget {
  const ScreenTitle(this.text, {super.key, this.trailing = const []});
  final String text;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(kGutter, 20, 8, 12),
    child: SizedBox(
      height: 48,
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(text, style: Face.title, maxLines: 1),
            ),
          ),
          ...trailing,
        ],
      ),
    ),
  );
}

class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(kGutter, 28, kGutter, 8),
      child: Text(text, style: Face.heading),
    ),
  );
}

/// A tappable line of settings or facts.
class PlateRow extends StatelessWidget {
  const PlateRow({
    super.key,
    required this.title,
    this.detail,
    this.trailing,
    this.onTap,
    this.color,
  });

  final String title;
  final String? detail;
  final Widget? trailing;
  final VoidCallback? onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 60),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(kGutter, 10, 16, 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Face.strong.copyWith(color: color)),
                  if (detail case final detail?)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        detail,
                        style: Face.small.copyWith(
                          color: context.palette.inkSoft,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (trailing case final trailing?) ...[
              const SizedBox(width: 12),
              trailing,
            ],
          ],
        ),
      ),
    ),
  );
}

class SwitchRow extends StatelessWidget {
  const SwitchRow({
    super.key,
    required this.title,
    this.detail,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String? detail;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: PlateRow(
      title: title,
      detail: detail,
      onTap: onChanged == null ? null : () => onChanged!(!value),
      trailing: Switch(value: value, onChanged: onChanged),
    ),
  );
}

/// Rows on one plate, divided by seams.
class PlateGroup extends StatelessWidget {
  const PlateGroup({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Material(
      color: p.plate,
      shape: Border.symmetric(horizontal: BorderSide(color: p.line)),
      child: Column(
        children: [
          for (final (index, child) in children.indexed) ...[
            if (index > 0) const Seam(indent: kGutter),
            child,
          ],
        ],
      ),
    );
  }
}

/// A line of text that needs to be noticed, marked with a bar in [color].
class Remark extends StatelessWidget {
  const Remark(this.text, {super.key, this.color});
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      border: Border(
        left: BorderSide(color: color ?? context.palette.index, width: 4),
      ),
    ),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(14, 2, 0, 2),
      child: Text(text, style: Face.body),
    ),
  );
}

/// A field with its label above it, where it stays readable while typing.
class LabelledField extends StatelessWidget {
  const LabelledField({
    super.key,
    required this.label,
    required this.controller,
    this.hint,
    this.error,
    this.helper,
    this.keyboardType,
    this.capitalization = TextCapitalization.none,
    this.action = TextInputAction.next,
    this.autofocus = false,
    this.lines = 1,
    this.style,
    this.focusNode,
    this.suffix,
    this.obscure = false,
    this.private = false,
    this.formatters,
    this.onChanged,
    this.onSubmitted,
  });

  final String label;
  final TextEditingController controller;
  final String? hint;
  final String? error;
  final String? helper;
  final TextInputType? keyboardType;
  final TextCapitalization capitalization;
  final TextInputAction action;
  final bool autofocus;
  final int lines;
  final TextStyle? style;
  final FocusNode? focusNode;
  final Widget? suffix;
  final bool obscure;

  /// Tells the keyboard not to learn from, suggest or correct this text.
  final bool private;
  final List<TextInputFormatter>? formatters;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      ExcludeSemantics(child: Text(label, style: Face.label)),
      const SizedBox(height: 6),
      Semantics(
        label: label,
        child: TextField(
          controller: controller,
          focusNode: focusNode,
          autofocus: autofocus,
          style: style ?? Face.body,
          minLines: lines,
          maxLines: obscure || lines == 1 ? 1 : 8,
          obscureText: obscure,
          inputFormatters: formatters,
          autocorrect: !private,
          enableSuggestions: !private,
          enableIMEPersonalizedLearning: false,
          smartDashesType: SmartDashesType.disabled,
          smartQuotesType: SmartQuotesType.disabled,
          keyboardType: keyboardType,
          textCapitalization: capitalization,
          textInputAction: lines > 1 ? TextInputAction.newline : action,
          onChanged: onChanged,
          onSubmitted: onSubmitted,
          decoration: InputDecoration(
            hintText: hint,
            errorText: error,
            helperText: helper,
            suffixIcon: suffix,
          ),
        ),
      ),
    ],
  );
}

/// A passphrase or password being typed, with a button to look at it.
class SecretField extends StatefulWidget {
  const SecretField({
    super.key,
    required this.label,
    required this.controller,
    this.error,
    this.helper,
    this.autofocus = false,
    this.action = TextInputAction.done,
    this.focusNode,
    this.onChanged,
    this.onSubmitted,
  });

  final String label;
  final TextEditingController controller;
  final String? error;
  final String? helper;
  final bool autofocus;
  final TextInputAction action;
  final FocusNode? focusNode;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  @override
  State<SecretField> createState() => _SecretFieldState();
}

class _SecretFieldState extends State<SecretField> {
  bool _shown = false;

  @override
  Widget build(BuildContext context) => LabelledField(
    label: widget.label,
    controller: widget.controller,
    focusNode: widget.focusNode,
    error: widget.error,
    helper: widget.helper,
    autofocus: widget.autofocus,
    action: widget.action,
    obscure: !_shown,
    private: true,
    style: _shown ? Face.mono : Face.body,
    keyboardType: TextInputType.visiblePassword,
    onChanged: widget.onChanged,
    onSubmitted: widget.onSubmitted,
    suffix: IconButton(
      tooltip: _shown ? 'Hide' : 'Show',
      icon: Icon(_shown ? Icons.visibility_off_sharp : Icons.visibility_sharp),
      onPressed: () => setState(() => _shown = !_shown),
    ),
  );
}

/// A button that shows it is busy and ignores taps meanwhile.
class WorkButton extends StatelessWidget {
  const WorkButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.busy = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: FilledButton(
      onPressed: busy ? null : onPressed,
      child: busy
          ? const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            )
          : Text(label),
    ),
  );
}

void showNotice(
  BuildContext context,
  String text, {
  String? action,
  VoidCallback? onAction,
}) => showNoticeOn(
  ScaffoldMessenger.of(context),
  text,
  action: action,
  onAction: onAction,
);

/// As [showNotice], for use after the screen that asked has gone.
void showNoticeOn(
  ScaffoldMessengerState messenger,
  String text, {
  String? action,
  VoidCallback? onAction,
}) {
  messenger
    ..clearSnackBars()
    ..showSnackBar(
      SnackBar(
        content: Text(text),
        duration: Duration(seconds: action == null ? 3 : 6),
        persist: false,
        action: action == null
            ? null
            : SnackBarAction(label: action, onPressed: onAction!),
      ),
    );
}

Future<bool> askToConfirm(
  BuildContext context, {
  required String title,
  required String text,
  required String confirm,
  bool destructive = false,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(text),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: destructive
                ? ButtonStyle(
                    foregroundColor: WidgetStatePropertyAll(
                      context.palette.stop,
                    ),
                  )
                : null,
            child: Text(confirm),
          ),
        ],
      ),
    ) ??
    false;

/// A sheet that rises from the bottom, with a title and room for a keyboard.
Future<T?> showPlate<T>(
  BuildContext context, {
  required String title,
  required WidgetBuilder builder,
}) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: SingleChildScrollView(
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(kGutter, 10, 8, 4),
              child: Row(
                children: [
                  Expanded(child: Text(title, style: Face.heading)),
                  IconButton(
                    tooltip: 'Close',
                    icon: const Icon(Icons.close_sharp),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            builder(context),
            const SizedBox(height: 12),
          ],
        ),
      ),
    ),
  ),
);
