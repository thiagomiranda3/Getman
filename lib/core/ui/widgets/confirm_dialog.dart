// Yes/no confirmation dialog for irreversible actions (delete, clear);
// destructive confirms tint the confirm button with the theme's error color.
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/name_prompt_dialog.dart'
    show NamePromptDialog;
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/l10n/l10n.dart';

/// A yes/no confirmation for irreversible actions (delete, clear). Mirrors
/// [NamePromptDialog]'s contract: the confirm button closes the dialog first,
/// then runs [onConfirm], so the caller can safely fire navigation or bloc
/// events without a deactivated context. Destructive confirms are tinted with
/// the theme's error color.
class ConfirmDialog extends StatelessWidget {
  const new({
    required this.title,
    required this.message,
    required this.onConfirm,
    super.key,
    this.confirmLabel,
    this.cancelLabel,
    this.focusCancel = false,
    this.destructive = true,
  });
  final String title;
  final String message;
  final String? confirmLabel;
  final String? cancelLabel;
  final bool focusCancel;
  final bool destructive;
  final VoidCallback onConfirm;

  /// Convenience wrapper around [showResponsiveDialog].
  static Future<void> show(
    BuildContext context, {
    required String title,
    required String message,
    required VoidCallback onConfirm,
    String? confirmLabel,
    String? cancelLabel,
    bool focusCancel = false,
    bool destructive = true,
  }) {
    return showResponsiveDialog<void>(
      context,
      builder: (_) => ConfirmDialog(
        title: title,
        message: message,
        onConfirm: onConfirm,
        confirmLabel: confirmLabel,
        cancelLabel: cancelLabel,
        focusCancel: focusCancel,
        destructive: destructive,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final dialog = ResponsiveDialogScaffold(
      title: Text(title),
      content: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: context.appLayout.dialogWidth),
        child: SingleChildScrollView(child: Text(message)),
      ),
      actions: [
        TextButton(
          autofocus: focusCancel,
          onPressed: () => dismissCurrentDialog(context),
          child: Text(cancelLabel ?? context.l10n.cancel),
        ),
        TextButton(
          onPressed: () {
            if (dismissCurrentDialog(context)) onConfirm();
          },
          style: destructive
              ? TextButton.styleFrom(foregroundColor: colorScheme.error)
              : null,
          child: Text(confirmLabel ?? context.l10n.delete),
        ),
      ],
    );
    // On phones a confirmation owns a Scaffold. Subscribing it to the
    // caller's messenger would bring unrelated actions (such as Undo) into
    // the modal route. Confirm callbacks run on the caller after dismissal.
    return context.isDialogFullscreen
        ? ScaffoldMessenger(child: dialog)
        : dialog;
  }
}
