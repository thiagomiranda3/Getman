// Clipboard routing shared by the URL field and command palette. Only an
// explicit paste reads clipboard text; structured data never enters the URL.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/core/processing/engine.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/core/ui/widgets/name_prompt_dialog.dart';
import 'package:getman/core/utils/json_utils.dart';
import 'package:getman/core/utils/request_conversion.dart';
import 'package:getman/core/utils/smart_paste.dart';
import 'package:getman/features/collections/presentation/widgets/spec_import_dialog.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/features/tabs/presentation/widgets/request_input.dart';
import 'package:getman/features/tabs/presentation/widgets/request_section_index.dart';
import 'package:getman/features/tabs/presentation/widgets/tab_groups.dart';
import 'package:getman/l10n/l10n.dart';

// URL, body, GraphQL and scripts share one pending clipboard edit per
// workspace. A cut becomes an edit only after a successful clipboard write.
// Switching away and back retires a read, even on the same open tab.
final _pending = Expando<RequestClipboardEdit>();

class RequestClipboardEdit {
  new _(this.tabs, this.target, {required this.cut})
    : ownsEditor = QuickSwitcher.watchEditor(tabs) {
    FocusManager.instance.addListener(_onFocusChanged);
  }

  static RequestClipboardEdit? begin(
    TabsBloc tabs,
    String tabId, {
    bool cut = false,
  }) {
    final target = tabs.state.activeDraft;
    if (tabs.isClosed || target == null || target.tabId != tabId) return null;
    _pending[tabs]?.cancel();
    return _pending[tabs] = RequestClipboardEdit._(tabs, target, cut: cut);
  }

  final bool cut;
  final FocusNode? _owner = FocusManager.instance.primaryFocus;
  final TabsBloc tabs;
  final RequestDraft target;
  final bool Function() ownsEditor;

  bool get active =>
      _pending[tabs] == this &&
      !tabs.isClosed &&
      ownsEditor() &&
      tabs.state.activeDraft == target;

  // A search or another editor can leave the URL and its selection intact.
  // Retire the paste as soon as focus moves there, even if it moves back.
  // A click on Send still leaves the paste in charge of the draft.
  void _onFocusChanged() {
    final focus = FocusManager.instance.primaryFocus;
    if (!active || (focus != _owner && isEditorFocus(focus))) cancel();
  }

  void stopWatchingFocus() =>
      FocusManager.instance.removeListener(_onFocusChanged);

  void cancel() {
    stopWatchingFocus();
    if (_pending[tabs] == this) _pending[tabs] = null;
  }
}

RequestClipboardEdit? pendingRequestEdit(TabsBloc tabs, String tabId) {
  final pending = _pending[tabs];
  return pending != null && pending.target.tabId == tabId && pending.active
      ? pending
      : null;
}

bool isSmartPastePending(TabsBloc tabs, String tabId) =>
    pendingRequestEdit(tabs, tabId)?.cut == false;

void cancelPendingSmartPaste(TabsBloc tabs) => _pending[tabs]?.cancel();

const int _largePaste = 64 * 1024;

// The browser owns plain text insertion, including its selection and Undo.
// Only claim a structured paste while the DOM event is still cancelable.
typedef BrowserPaste = ({String text, FutureOr<SmartPaste?> result});

BrowserPaste? prepareBrowserPaste(String text) {
  if (text.length > _largePaste) {
    final value = text.trim();
    final object = value.startsWith('{') && !value.startsWith('{{');
    final array =
        value.startsWith('[') && !RegExp(r'^\[[\da-fA-F]*:').hasMatch(value);
    if (object || array) {
      if (!value.endsWith(object ? '}' : ']')) return null;
      return (text: text, result: _largeJsonPaste(value));
    }
  }
  final result = SmartPaste.parse(text);
  if (result == null || result.kind == PasteKind.url) return null;
  return (text: text, result: result);
}

Future<SmartPaste?> _largeJsonPaste(String value) async {
  // compute runs on the UI thread on web. A positive worker validation
  // avoids materializing a large decoded object just to inspect its type.
  // A potential OpenAPI document still needs the exact top-level key check.
  final possibleSpec =
      value.startsWith('{') &&
      (value.contains(r'\u') ||
          (value.contains('"paths"') &&
              (value.contains('"openapi"') || value.contains('"swagger"'))));
  if (!possibleSpec &&
      await processDocument<List<int>>(DocumentTask.validate, value) != null) {
    return SmartPaste(PasteKind.json, value);
  }
  return SmartPaste.parse(value);
}

Future<void> smartPaste(
  BuildContext context,
  String tabId, {
  ValueChanged<String>? insertText,
  bool Function()? selectionIsCurrent,
  BrowserPaste? input,
}) async {
  // The command palette can still be returning focus to the editor.
  FocusManager.instance.applyFocusChangesIfNeeded();
  if (!context.mounted) return;
  final tabs = context.read<TabsBloc>();
  final attempt = RequestClipboardEdit.begin(tabs, tabId);
  if (attempt == null) return;

  bool current() =>
      attempt.active &&
      context.mounted &&
      ModalRoute.of(context)?.isCurrent != false &&
      (selectionIsCurrent?.call() ?? true);

  try {
    final strings = context.l10n;
    final String text;
    try {
      text =
          input?.text ??
          (await Clipboard.getData(Clipboard.kTextPlain))?.text ??
          '';
    } on Exception {
      if (context.mounted && current()) {
        showAppSnackBar(context, strings.pasteFailed);
      }
      return;
    }
    if (!current()) return;
    final paste = input != null
        ? await input.result
        : text.length > _largePaste
        ? await compute(SmartPaste.parse, text)
        : SmartPaste.parse(text);
    if (!context.mounted || !current()) return;
    final config = tabs.state.activeTab!.config;
    if (insertText != null &&
        (config.kind != RequestKind.http ||
            paste == null ||
            paste.kind == PasteKind.url)) {
      if (text.isNotEmpty) insertText(text);
      return;
    }
    if (paste == null) {
      showAppSnackBar(context, strings.pasteUnknown);
      return;
    }
    await _apply(
      context,
      attempt,
      paste,
      direct: insertText != null && paste.kind == PasteKind.curl,
      selectionIsCurrent: selectionIsCurrent,
    );
  } finally {
    attempt.cancel();
  }
}

Future<void> _apply(
  BuildContext context,
  RequestClipboardEdit attempt,
  SmartPaste paste, {
  required bool direct,
  bool Function()? selectionIsCurrent,
}) async {
  final strings = context.l10n;
  final tabs = attempt.tabs;
  final target = attempt.target;
  // A confirmation can focus its own fields and clear the URL selection.
  // Guard the request revision from here, except for direct cURL, which
  // needs the original selection and focus through import and formatting.
  if (!direct) attempt.stopWatchingFocus();
  bool current() =>
      attempt.active &&
      context.mounted &&
      ModalRoute.of(context)?.isCurrent != false;
  if (paste.kind == PasteKind.spec) {
    SpecImportDialog.openImporter(context, initialText: paste.text);
    return;
  }
  if (paste.kind == PasteKind.environment) {
    final environments = context.read<EnvironmentsBloc>();
    await NamePromptDialog.show(
      context,
      title: strings.pasteEnv,
      onConfirm: (name) {
        environments.add(
          AddEnvironment(
            EnvironmentEntity(
              name: name,
              variables: paste.values,
              secretKeys: paste.values.keys
                  .where(
                    (key) => RegExp(
                      'secret|token|password|passwd|key|credential',
                      caseSensitive: false,
                    ).hasMatch(key),
                  )
                  .toSet(),
            ),
          ),
        );
      },
    );
    return;
  }
  final (message, index) = switch (paste.kind) {
    PasteKind.headers => (strings.pasteHeaders, 2),
    PasteKind.json => (strings.pasteJson, 3),
    PasteKind.query => (strings.pasteQuery, 0),
    PasteKind.bearer => (strings.pasteAuth, 1),
    PasteKind.curl => (strings.pasteRequest, 0),
    PasteKind.url => (strings.pasteUrl, 0),
    _ => throw StateError('Not a request edit'),
  };
  final section = context.read<RequestSectionIndex?>();
  // The URL shortcut accepts cURL directly. The command palette and other
  // structured pastes require confirmation before preparing the edit.
  if (!direct) {
    var confirmed = false;
    await ConfirmDialog.show(
      context,
      title: strings.smartPaste,
      message: message,
      confirmLabel: strings.pasteApply,
      destructive: false,
      onConfirm: () => confirmed = true,
    );
    if (!confirmed || !current()) return;
  }

  var updated = paste.kind == PasteKind.curl
      ? await importCurl(paste.text, target.requestId)
      : paste.apply(tabs.state.activeTab!.config);
  if (!context.mounted || !current()) return;
  if (updated == null) {
    showAppSnackBar(context, strings.invalidCurl);
    return;
  }
  // Publish one revocable change. A raw intermediate body would occupy a
  // second Undo step and its delayed formatting could invalidate Redo.
  if (paste.kind == PasteKind.json || paste.kind == PasteKind.curl) {
    final body = await JsonUtils.prettify(updated.body);
    if (!current()) return;
    if (body != updated.body) updated = updated.copyWith(body: body);
  }
  if (direct && !(selectionIsCurrent?.call() ?? true)) return;
  final applied = Completer<bool>();
  tabs.add(ApplySmartPaste(target, updated, applied));
  if (await applied.future &&
      context.mounted &&
      _pending[tabs] == attempt &&
      attempt.ownsEditor() &&
      tabs.state.activeTab?.tabId == target.tabId) {
    section?.openSection(target.tabId, index);
  }
}
