// Single-line (or multiline) name/text prompt dialog used across
// collections/tabs for rename, new-folder, and save-to-collection flows.
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/l10n/l10n.dart';

/// Single-line name prompt used across collections / tabs for rename,
/// new-folder, save-to-collection, etc. Caller receives the final text via
/// [onConfirm] — pressing confirm closes the dialog first, so the caller can
/// safely trigger navigation or bloc events without a deactivated context.
class NamePromptDialog extends StatefulWidget {
  const new({
    required this.title,
    required this.onConfirm,
    super.key,
    this.initialText,
    this.hintText,
    this.confirmLabel,
    this.cancelLabel,
    this.beforeConfirm,
    this.allowEmpty = false,
    this.multiline = false,
    this.obscureText = false,
  });
  final String title;
  final String? initialText;
  final String? hintText;
  final String? confirmLabel;
  final String? cancelLabel;
  final ValueChanged<String> onConfirm;

  /// Optionally validate or apply a draft first. An error keeps the text
  /// here. Only an accepted value may close the dialog and run [onConfirm].
  final Future<String?> Function(String)? beforeConfirm;

  /// When true, an empty value is allowed (confirm stays enabled) — used by
  /// free-text fields like a description that can legitimately be cleared.
  final bool allowEmpty;

  /// When true, the field grows to multiple lines (notes / descriptions).
  final bool multiline;
  final bool obscureText;

  /// Convenience wrapper around [showDialog] that builds a [NamePromptDialog].
  static Future<void> show(
    BuildContext context, {
    required String title,
    required ValueChanged<String> onConfirm,
    String? initialText,
    String? hintText,
    String? confirmLabel,
    String? cancelLabel,
    Future<String?> Function(String)? beforeConfirm,
    bool allowEmpty = false,
    bool multiline = false,
    bool obscureText = false,
  }) {
    return showResponsiveDialog<void>(
      context,
      builder: (_) => NamePromptDialog(
        title: title,
        initialText: initialText,
        hintText: hintText,
        confirmLabel: confirmLabel,
        cancelLabel: cancelLabel,
        beforeConfirm: beforeConfirm,
        allowEmpty: allowEmpty,
        multiline: multiline,
        obscureText: obscureText,
        onConfirm: onConfirm,
      ),
    );
  }

  @override
  State<NamePromptDialog> createState() => _NamePromptDialogState();
}

class _NamePromptDialogState extends State<NamePromptDialog> {
  late final TextEditingController _controller;
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialText ?? '');
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!mounted || _submitting || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final value = _controller.text;
    if (!widget.allowEmpty && value.trim().isEmpty) {
      return; // matches the disabled-confirm guard
    }
    final check = widget.beforeConfirm;
    if (check != null) {
      _submitting = true;
      final error = await check(value);
      _submitting = false;
      if (!mounted || _controller.text != value) return;
      if (error != null) {
        setState(() => _error = error);
        return;
      }
    }
    if (dismissCurrentDialog(context)) widget.onConfirm(value);
  }

  @override
  Widget build(BuildContext context) {
    return ResponsiveDialogScaffold(
      title: Text(widget.title),
      content: TextField(
        key: const ValueKey('name_prompt_field'),
        controller: _controller,
        autofocus: true,
        obscureText: widget.obscureText,
        enableSuggestions: !widget.obscureText,
        autocorrect: !widget.obscureText,
        enableIMEPersonalizedLearning: !widget.obscureText,
        minLines: widget.multiline ? 3 : 1,
        maxLines: widget.multiline ? 6 : 1,
        keyboardType: widget.multiline ? TextInputType.multiline : null,
        decoration: InputDecoration(
          hintText: widget.hintText,
          error: _error == null ? null : Text(_error!),
        ),
        // Multiline fields use Enter for newlines; submit via the button.
        onSubmitted: widget.multiline ? null : (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => dismissCurrentDialog(context),
          child: Text(widget.cancelLabel ?? context.l10n.cancel),
        ),
        // Disable confirm while the field is empty so the no-op isn't silent
        // (unless empty is explicitly allowed, e.g. clearing a description).
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _controller,
          builder: (context, value, _) => TextButton(
            onPressed: (!widget.allowEmpty && value.text.trim().isEmpty)
                ? null
                : _submit,
            child: Text(widget.confirmLabel ?? context.l10n.save),
          ),
        ),
      ],
    );
  }
}
