// Explain the displayed result without retaining URL, credentials, variables
// or editor text. A saved collection baseline and a send are independent.
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/entities/response_history_entry.dart';
import 'package:getman/l10n/l10n.dart';

typedef ResponseNotice = ({IconData icon, String label, String detail});

String? sentEnvironmentLabel(AppLocalizations strings, ResponseOrigin? origin) {
  if (origin == null) return null;
  if (origin.environmentId == null) return strings.sentWithoutEnvironment;
  final name = origin.environmentName?.trim();
  if (name == null || name.isEmpty) return null;
  return strings.sentWithEnvironment(name);
}

/// Update only on an environment switch or when the first edit invalidates
/// the displayed result. Avoid rebuilding the response on each keystroke.
ResponseNotice? responseNotice(BuildContext context, HttpRequestTabEntity tab) {
  if (tab.response == null || tab.viewingOlderResponse) return null;
  final text = context.l10n;
  if (tab.runningPostScript) {
    return (
      icon: Icons.code_rounded,
      label: text.scripts,
      detail: text.runningPost,
    );
  }
  if (tab.isSending) return null;
  final origin = tab.responseOrigin;
  final execution = tab.scriptExecutionResult;
  // Interrupted input belongs to the attempted send, even while inspecting
  // an older entry. ResponseSummary reports it separately from the timeline.
  final cancelled =
      execution != null && execution.cancelled && !execution.inputInterrupted;
  final stopped = execution?.postResponseStopped ?? false;
  final blocked = execution?.error != null && execution?.response == null;
  final edited = tab.editedSinceResponse;
  final snapshot = tab.viewingHistorySnapshot;
  final changed =
      origin != null &&
      origin.environmentId !=
          context.select<SettingsBloc?, String?>(
            (bloc) => bloc?.state.settings.activeEnvironmentId,
          );
  if (!cancelled && !blocked && !edited && !changed && !snapshot) return null;
  final (icon, label) = switch (true) {
    _ when stopped => (Icons.code_off_rounded, text.scriptStopped),
    _ when cancelled => (Icons.cancel_outlined, text.cancelled),
    _ when blocked => (Icons.history, text.previousResponse),
    _ when changed => (
      Icons.swap_horiz,
      origin.environmentName ?? text.environmentLabel,
    ),
    _ when edited => (Icons.edit_outlined, text.responseEdited),
    _ => (Icons.history, text.historyLabel),
  };
  return (
    icon: icon,
    label: label,
    detail: [
      if (stopped)
        text.responseAfterScriptStop
      else if (cancelled)
        text.previousAfterCancel,
      if (blocked) text.previousAfterScriptError,
      if (snapshot) text.historyResponsePreview,
      if (edited) text.editedAfterSend,
      if (changed) text.differentEnvironment,
      ?sentEnvironmentLabel(text, origin),
    ].join('\n'),
  );
}
