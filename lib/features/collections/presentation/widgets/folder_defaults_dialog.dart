// Local draft of a folder's HTTP defaults. Nothing is sent or trusted here.
// Keep raw header rows until SAVE so duplicate names can still be corrected.
import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/domain/entities/auth_config.dart';
import 'package:getman/core/domain/entities/folder_defaults.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/branded_tab_bar.dart';
import 'package:getman/core/ui/widgets/draft_exit_guard.dart';
import 'package:getman/core/ui/widgets/key_value_list_editor.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/widgets/collection_action_origin.dart';
import 'package:getman/features/scripting/presentation/widgets/scripts_tab_view.dart';
import 'package:getman/features/tabs/presentation/widgets/auth_tab_view.dart';
import 'package:getman/features/tabs/presentation/widgets/json_code_editor.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:re_editor/re_editor.dart';

Future<void> showFolderDefaults(
  BuildContext context,
  CollectionNodeEntity node,
) {
  final origin = CollectionActionOrigin.capture(
    context,
    context.read<CollectionsBloc>(),
  );
  return showResponsiveDialog<void>(
    context,
    builder: (_) => ScaffoldMessenger(
      child: DefaultTabController(
        length: 4,
        child: _DefaultsEditor(node, origin),
      ),
    ),
  );
}

class _DefaultsEditor extends StatefulWidget {
  const new(this.node, this.origin);
  final CollectionNodeEntity node;
  final CollectionActionOrigin origin;
  @override
  State<_DefaultsEditor> createState() => _DefaultsEditorState();
}

class _DefaultsEditorState extends State<_DefaultsEditor> {
  // Reparent the existing content when the dialog switches between a
  // full-screen page and a card. The child owns local drafts and Undo.
  final GlobalKey _content = GlobalKey();
  bool _saving = false;
  late final FolderDefaults source = widget.node.folderDefaults;
  late final AuthConfig _initialAuth = source.auth.isEmpty
      ? const AuthConfig(type: AuthType.inherit)
      : AuthConfig.fromMap(source.auth);
  late AuthConfig auth = _initialAuth;
  late final _HeaderRows _initialHeaders = [
    for (final entry in source.headers.entries) (entry.key, entry.value),
  ];
  late _HeaderRows headerRows = _initialHeaders;
  late final CodeLineEditingController script = createScriptCodeController()
    ..text = source.preRequest;
  late final CodeLineEditingController postScript = createScriptCodeController()
    ..text = source.postResponse;

  // re_editor treats CRLF and CR as LF. Keep even mixed endings verbatim
  // when only a different default changed. Read scripts on exit or Save.
  String _scriptText(CodeLineEditingController editor, String original) {
    final text = editor.text;
    if (!original.contains('\r')) return text;
    final normalized = original.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    return text == normalized ? original : text;
  }

  bool _hasChanges() =>
      auth != _initialAuth ||
      !const IterableEquality<(String, String)>().equals(
        headerRows.where((row) => row != ('', '')),
        _initialHeaders.where((row) => row != ('', '')),
      ) ||
      _scriptText(script, source.preRequest) != source.preRequest ||
      _scriptText(postScript, source.postResponse) != source.postResponse;

  @override
  void dispose() {
    script.dispose();
    postScript.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!mounted || _saving || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final names = {'authorization'};
    final headers = <String, String>{};
    for (final (key, value) in headerRows) {
      final name = key.trim();
      if (name.isEmpty) continue;
      if (!names.add(name.toLowerCase())) {
        showAppSnackBar(context, context.l10n.folderHeaderError);
        return;
      }
      headers[name] = value;
    }
    final map = switch (auth.type) {
      AuthType.inherit => const <String, String>{},
      AuthType.none => const {'type': 'noauth'},
      _ => auth.toMap(),
    };
    for (final name in ['token', 'password', 'value', 'clientSecret']) {
      final value = map[name] ?? '';
      if (value.isNotEmpty && !RegExp(r'^\{\{[^{}]+\}\}$').hasMatch(value)) {
        showAppSnackBar(context, context.l10n.folderVariable);
        return;
      }
    }
    if (widget.origin.current()) {
      _saving = true;
      final accepted = Completer<bool>();
      widget.origin.bloc.add(
        UpdateFolderDefaults(
          widget.node.id,
          FolderDefaults(
            auth: map,
            headers: headers,
            preRequest: _scriptText(script, source.preRequest),
            postResponse: _scriptText(postScript, source.postResponse),
          ),
          expected: source,
          canApply: widget.origin.current,
          accepted: accepted,
        ),
      );
      final saved = await accepted.future;
      _saving = false;
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (saved) {
        dismissCurrentDialog(context);
        return;
      }
    }
    showAppSnackBar(context, context.l10n.collectionDraftConflict);
  }

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final s = context.l10n;
    final dialog = ResponsiveDialogScaffold(
      title: DialogHeading(
        Icons.tune,
        '${s.folderDefaults} · ${widget.node.name}',
      ),
      content: SizedBox(
        key: _content,
        width: layout.settingsDialogWidth,
        height: layout.settingsDialogHeight,
        child: Column(
          children: [
            Text(s.folderDefaultsHelp),
            BrandedTabBar(
              labels: [s.auth, s.headers, s.preRequest, s.postResponse],
              isScrollable: true,
            ),
            Expanded(
              child: TabBarView(
                children: [
                  // TabBarView can discard an unfocused page. Read the
                  // latest draft on remount without rebuilding each key.
                  Builder(
                    builder: (_) => AuthTabView.folder(
                      folderAuth: auth,
                      onFolderAuth: (v) => auth = v,
                    ),
                  ),
                  _HeaderPage(
                    readRows: () => headerRows,
                    onChanged: (rows) => headerRows = rows,
                  ),
                  JsonCodeEditor(controller: script, autofocus: false),
                  JsonCodeEditor(controller: postScript, autofocus: false),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => dismissCurrentDialog(context),
          child: Text(s.cancel),
        ),
        FilledButton(onPressed: _save, child: Text(s.save)),
      ],
    );
    return DraftExitGuard(
      hasChanges: _hasChanges,
      isComposing: () => script.isComposing || postScript.isComposing,
      child: DialogFeedbackSurface(respectPopScope: true, child: dialog),
    );
  }
}

typedef _HeaderRows = List<(String, String)>;

// Keep the editor and its row controllers alive between sections. The
// dialog also needs raw pairs for SAVE and for a change of layout.
class _HeaderPage extends StatefulWidget {
  const new({required this.readRows, required this.onChanged});
  final _HeaderRows Function() readRows;
  final ValueChanged<_HeaderRows> onChanged;

  @override
  State<_HeaderPage> createState() => _HeaderPageState();
}

class _HeaderPageState extends State<_HeaderPage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return KeyValueListEditor<_HeaderRows>(
      fieldPrefix: 'folder_header',
      items: widget.readRows(),
      decode: (rows) => rows,
      // Omit only the editor's automatic trailing blank. A value typed
      // before its name still belongs to the user's draft.
      encode: (rows) =>
          rows.lastOrNull == ('', '') ? rows.sublist(0, rows.length - 1) : rows,
      equals: const ListEquality<(String, String)>().equals,
      onChanged: widget.onChanged,
    );
  }
}
