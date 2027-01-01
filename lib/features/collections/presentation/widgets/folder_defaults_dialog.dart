// Local draft of a folder's HTTP defaults. Nothing is sent or trusted here.
import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/domain/entities/auth_config.dart';
import 'package:getman/core/domain/entities/folder_defaults.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/branded_tab_bar.dart';
import 'package:getman/core/ui/widgets/key_value_list_editor.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/core/utils/equality.dart';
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
    builder: (_) => ScaffoldMessenger(child: _DefaultsEditor(node, origin)),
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
  bool _saving = false;
  late final FolderDefaults source = widget.node.folderDefaults;
  late AuthConfig auth = source.auth.isEmpty
      ? const AuthConfig(type: AuthType.inherit)
      : AuthConfig.fromMap(source.auth);
  late Map<String, String> headers = source.headers;
  late final CodeLineEditingController script = createScriptCodeController()
    ..text = source.preRequest;
  late final CodeLineEditingController postScript = createScriptCodeController()
    ..text = source.postResponse;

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
    final names = headers.keys.map((k) => k.trim().toLowerCase()).toSet();
    if (names.contains('authorization') || names.length != headers.length) {
      showAppSnackBar(context, context.l10n.folderHeaderError);
      return;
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
            preRequest: script.text,
            postResponse: postScript.text,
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
        width: layout.settingsDialogWidth,
        height: layout.settingsDialogHeight,
        child: DefaultTabController(
          length: 4,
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
                    AuthTabView.folder(
                      folderAuth: auth,
                      onFolderAuth: (v) => auth = v,
                    ),
                    KeyValueListEditor<Map<String, String>>(
                      fieldPrefix: 'folder_header',
                      items: headers,
                      decode: (map) => [
                        for (final e in map.entries) (e.key, e.value),
                      ],
                      encode: (rows) => {
                        for (final (key, value) in rows)
                          if (key.trim().isNotEmpty) key.trim(): value,
                      },
                      equals: stringMapEquality.equals,
                      onChanged: (map) => headers = map,
                    ),
                    JsonCodeEditor(controller: script, autofocus: false),
                    JsonCodeEditor(controller: postScript, autofocus: false),
                  ],
                ),
              ),
            ],
          ),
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
    return DialogFeedbackSurface(child: dialog);
  }
}
