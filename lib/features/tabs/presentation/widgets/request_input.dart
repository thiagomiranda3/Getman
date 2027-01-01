// A one-time value belongs to one send. The pre-request script can run
// after the user has moved to another tab, editor, environment or dialog.
// Bind the owner before that work. Only a request actually needing input
// evaluates the guard. Normal background sends stay independent.
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/name_prompt_dialog.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/features/tabs/domain/logic/one_time_input.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/widgets/tab_groups.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:re_editor/re_editor.dart' show CodeEditor;

/// A pending paste or review must yield to another text or code editor.
bool isEditorFocus(FocusNode? focus) {
  final context = focus?.context;
  return context != null &&
      context.mounted &&
      (context.findAncestorStateOfType<EditableTextState>() != null ||
          context.findAncestorWidgetOfExactType<CodeEditor>() != null);
}

PromptInput promptForRequest({
  required String tabId,
  required TabsBloc tabs,
  required SettingsBloc settings,
  required NavigatorState? navigator,
}) {
  final draft = tabs.state.activeDraft;
  final environment = settings.state.settings.activeEnvironmentId;
  final focus = FocusManager.instance.primaryFocus;
  final ownsEditor = QuickSwitcher.watchEditor(tabs);
  var answered = false;

  bool ownsTab() {
    final active = tabs.state.activeTab;
    return !tabs.isClosed &&
        ownsEditor() &&
        !settings.isClosed &&
        tabs.state.activeDraft == draft &&
        active?.tabId == tabId &&
        active?.isSending == true &&
        environment == settings.state.settings.activeEnvironmentId;
  }

  return (name, host) async {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (navigator == null ||
        !navigator.mounted ||
        navigator.canPop() ||
        (lifecycle != null && lifecycle != AppLifecycleState.resumed) ||
        !ownsTab() ||
        (!answered && focus != FocusManager.instance.primaryFocus)) {
      throw const InputInterrupted();
    }
    final context = navigator.context;
    String? result;
    await NamePromptDialog.show(
      context,
      title: '${context.l10n.transientInput} · $host',
      obscureText: true,
      hintText: name,
      onConfirm: (value) => result = value,
    );
    if (result == null) return null;
    if (!navigator.mounted || !ownsTab()) throw const InputInterrupted();
    // Popping the previous prompt restores focus asynchronously. Consecutive
    // input names belong to one uninterrupted modal interaction.
    answered = true;
    return result;
  };
}
