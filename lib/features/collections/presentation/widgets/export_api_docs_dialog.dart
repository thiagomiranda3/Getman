// Dialog to export a collection node as API docs: OpenAPI 3.0.3
// (JSON/YAML) or Markdown, resolved against an optional environment for
// variable substitution. `buildExport` is a pure, unit-testable
// build+serialize step; the dialog itself only picks format/environment
// and closes after a confirmed save or browser download request. Recheck
// live inputs after the worker finishes, before handing bytes to the picker.
import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/core/utils/apidoc/collection_to_api_doc.dart';
import 'package:getman/core/utils/apidoc/markdown_doc_serializer.dart';
import 'package:getman/core/utils/apidoc/openapi_serializer.dart';
import 'package:getman/core/utils/json_file_io.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:getman/l10n/l10n.dart';

enum ExportDocFormat { openApiJson, openApiYaml, markdown }

/// Pure build+serialize step (no picker / context) so it is unit-testable.
@visibleForTesting
({String content, String fileName, List<String> ext, List<String> warnings})
buildExport(
  CollectionNodeEntity node,
  EnvironmentEntity? env,
  ExportDocFormat format,
) {
  final doc = CollectionToApiDoc.build(node, env: env);
  final slug = slugFilename(node.name);
  switch (format) {
    case ExportDocFormat.openApiJson:
      return (
        content: OpenApiSerializer.toJson(doc),
        fileName: '$slug.openapi.json',
        ext: const ['json'],
        warnings: doc.warnings,
      );
    case ExportDocFormat.openApiYaml:
      return (
        content: OpenApiSerializer.toYaml(doc),
        fileName: '$slug.openapi.yaml',
        ext: const ['yaml'],
        warnings: doc.warnings,
      );
    case ExportDocFormat.markdown:
      return (
        content: MarkdownDocSerializer.toMarkdown(doc),
        fileName: '$slug.md',
        ext: const ['md'],
        warnings: doc.warnings,
      );
  }
}

class ExportApiDocsDialog extends StatefulWidget {
  const new({required this.node, super.key});
  final CollectionNodeEntity node;

  static final _open = Expando<bool>();

  static Future<void> show(
    BuildContext context,
    CollectionNodeEntity node,
  ) async {
    final navigator = Navigator.of(context, rootNavigator: true);
    if (_open[navigator] == true) return;
    // A phone action sheet can disappear before the dialog builder runs.
    final envs = context.read<EnvironmentsBloc>();
    final settings = context.read<SettingsBloc>();
    final collections = context.read<CollectionsBloc?>();
    _open[navigator] = true;
    try {
      await showResponsiveDialog<void>(
        context,
        builder: (_) => MultiBlocProvider(
          providers: [
            BlocProvider.value(value: envs),
            BlocProvider.value(value: settings),
            if (collections != null) BlocProvider.value(value: collections),
          ],
          child: ExportApiDocsDialog(node: node),
        ),
      );
    } finally {
      _open[navigator] = null;
    }
  }

  @override
  State<ExportApiDocsDialog> createState() => _ExportApiDocsDialogState();
}

class _ExportApiDocsDialogState extends State<ExportApiDocsDialog> {
  ExportDocFormat _format = ExportDocFormat.openApiJson;
  bool _exporting = false;
  // The browser save adapter can finish before the next frame. A second
  // activation of the old button still belongs to the previous attempt.
  int _attempt = 0;
  String? _envId; // null = No Environment
  String? _error;

  @override
  void initState() {
    super.initState();
    final active = context
        .read<SettingsBloc>()
        .state
        .settings
        .activeEnvironmentId;
    final envs = context.read<EnvironmentsBloc>().state.environments;
    _envId = envs.any((e) => e.id == active) ? active : null;
  }

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final attempt = _attempt;
    Future<void> submit() => _export(attempt);
    final envs = context.select<EnvironmentsBloc, List<EnvironmentEntity>>(
      (bloc) => bloc.state.environments,
    );
    if (_envId != null && !envs.any((e) => e.id == _envId)) {
      _envId = null;
      _error = context.l10n.exportSourceChanged;
    }

    return ResponsiveDialogScaffold(
      title: Text(context.l10n.exportDocs),
      content: SizedBox(
        width: layout.dialogWidth,
        child: SingleChildScrollView(child: _choices(envs)),
      ),
      // Glass scrolls the entire content panel. Keep failures in the footer
      // with the retry action so they stay visible at any scroll position.
      actions: [
        SizedBox(
          width: layout.dialogWidth,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_error case final message?) ...[
                Semantics(
                  liveRegion: true,
                  child: Text(
                    message,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
                SizedBox(height: layout.tabSpacing),
              ],
              OverflowBar(
                alignment: MainAxisAlignment.end,
                spacing: layout.tabSpacing,
                overflowSpacing: layout.tabSpacing,
                overflowAlignment: OverflowBarAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => dismissCurrentDialog(context),
                    child: Text(context.l10n.cancel),
                  ),
                  TextButton(
                    key: const ValueKey('export_confirm'),
                    onPressed: _exporting ? null : submit,
                    child: Text(context.l10n.exportAction),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _choices(List<EnvironmentEntity> envs) {
    final layout = context.appLayout;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.l10n.formatLabel,
          style: TextStyle(fontWeight: context.appTypography.titleWeight),
        ),
        RadioGroup<ExportDocFormat>(
          groupValue: _format,
          onChanged: (v) {
            if (_exporting || v == null) return;
            setState(() {
              _format = v;
              _error = null;
            });
          },
          // A transparency Material gives the radio rows their own ink
          // surface. Under the glass theme the dialog wraps its content in a
          // frosted card (a colored DecoratedBox); Flutter 3.44 asserts when
          // a (Radio)ListTile's nearest background ancestor is that colored
          // box rather than a Material.
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              children: [
                RadioListTile<ExportDocFormat>(
                  enabled: !_exporting,
                  key: const ValueKey('fmt_openapi_json'),
                  value: ExportDocFormat.openApiJson,
                  title: const Text('OpenAPI 3.0.3 (JSON)'),
                ),
                RadioListTile<ExportDocFormat>(
                  enabled: !_exporting,
                  key: const ValueKey('fmt_openapi_yaml'),
                  value: ExportDocFormat.openApiYaml,
                  title: const Text('OpenAPI 3.0.3 (YAML)'),
                ),
                RadioListTile<ExportDocFormat>(
                  enabled: !_exporting,
                  key: const ValueKey('fmt_markdown'),
                  value: ExportDocFormat.markdown,
                  title: const Text('Markdown'),
                ),
              ],
            ),
          ),
        ),
        SizedBox(height: layout.tabSpacing),
        Text(
          context.l10n.environment,
          style: TextStyle(fontWeight: context.appTypography.titleWeight),
        ),
        DropdownButton<String?>(
          key: const ValueKey('export_env_dropdown'),
          isExpanded: true,
          value: _envId,
          items: [
            DropdownMenuItem<String?>(child: Text(context.l10n.noEnvironment)),
            for (final e in envs)
              DropdownMenuItem<String?>(value: e.id, child: Text(e.name)),
          ],
          onChanged: _exporting
              ? null
              : (v) {
                  if (_exporting || !mounted) return;
                  setState(() {
                    _envId = v;
                    _error = null;
                  });
                },
        ),
        SizedBox(height: layout.tabSpacing),
        Text(
          context.l10n.exportShareReminder,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }

  CollectionNodeEntity? _node() {
    final collections = context.read<CollectionsBloc?>();
    if (collections == null) return widget.node;
    return CollectionsTreeHelper.findNode(
      collections.state.collections,
      widget.node.id,
    );
  }

  EnvironmentEntity? _environment() => context
      .read<EnvironmentsBloc>()
      .state
      .environments
      .firstWhereOrNull((e) => e.id == _envId);

  Future<void> _export(int attempt) async {
    if (!mounted ||
        _exporting ||
        attempt != _attempt ||
        ModalRoute.isCurrentOf(context) != true) {
      return;
    }
    _attempt++;
    final node = _node();
    final env = _environment();
    final strings = context.l10n;
    if (node == null || _envId != env?.id) {
      setState(() {
        _error = node == null
            ? strings.exportSourceMissing
            : strings.exportSourceChanged;
      });
      return;
    }
    setState(() {
      _exporting = true;
      _error = null;
    });
    try {
      final out = await compute(_buildExportInBackground, (
        node,
        _withoutSecrets(env),
        _format,
      ), debugLabel: 'export.apiDocs');
      if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
      // A value can become masked while the worker is building the document.
      if (_node() != node || _environment() != env) {
        _error = strings.exportSourceChanged;
        return;
      }
      final messenger = ScaffoldMessenger.maybeOf(context);
      final result = await saveFileBytes(
        bytes: out.bytes,
        fileName: out.fileName,
        dialogTitle: strings.exportDocs,
        allowedExtensions: out.ext,
      );
      if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
      switch (result.status) {
        case FileSaveStatus.cancelled:
          return;
        case FileSaveStatus.failed:
          _error = strings.saveFailed;
        case FileSaveStatus.saved:
        case FileSaveStatus.downloadRequested:
          if (dismissCurrentDialog(context)) {
            result.showFeedback(
              messenger,
              strings,
              warning: out.warning?.message(strings),
            );
          }
      }
    } on Object {
      _error = strings.exportFailed;
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }
}

// A restricted key shadows an ordinary value of the same name, even in
// legacy data. Keep both kinds of private value out of the worker.
EnvironmentEntity? _withoutSecrets(EnvironmentEntity? env) {
  if (env == null || (env.secretKeys.isEmpty && env.restricted.isEmpty)) {
    return env;
  }
  final visible = Map.of(env.variables);
  env.maskedKeys.forEach(visible.remove);
  return env.copyWith(variables: visible, restricted: const {});
}

// API-doc warnings may include a full URL or request name. Return just the
// first warning category from the worker, never those private values.
enum _ExportWarning {
  server,
  body,
  scripts,
  other;

  static _ExportWarning? from(String? warning) {
    if (warning == null) return null;
    if (warning.startsWith('Could not determine a server URL')) return server;
    if (warning.startsWith('Request body for ')) return body;
    if (warning == 'Scripts are not included in generated code') return scripts;
    return other;
  }

  String message(AppLocalizations s) => switch (this) {
    server => s.exportUnknownServer,
    body => s.exportInvalidJsonBody,
    scripts => s.exportScriptsSkipped,
    other => s.exportWarning,
  };
}

({Uint8List bytes, String fileName, List<String> ext, _ExportWarning? warning})
_buildExportInBackground(
  (CollectionNodeEntity, EnvironmentEntity?, ExportDocFormat) input,
) {
  final out = buildExport(input.$1, input.$2, input.$3);
  return (
    bytes: utf8.encode(out.content),
    fileName: out.fileName,
    ext: out.ext,
    warning: _ExportWarning.from(out.warnings.firstOrNull),
  );
}
