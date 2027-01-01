// Two-step OpenAPI 3.x / Swagger 2.0 importer dialog: pick a source (file,
// paste, URL) and parse, then a selectable preview before committing. See
// the class doc below for the bloc-agnostic wiring contract.
import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/network/network_service.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/core/utils/json_file_io.dart';
import 'package:getman/core/utils/openapi/collection_builder.dart';
import 'package:getman/core/utils/openapi/import_selection.dart';
import 'package:getman/core/utils/openapi/normalized_api.dart';
import 'package:getman/core/utils/openapi/public_spec.dart';
import 'package:getman/core/utils/openapi/spec_loader.dart';
import 'package:getman/core/utils/openapi/spec_normalizer.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/presentation/widgets/collection_action_origin.dart';
import 'package:getman/features/collections/presentation/widgets/collection_import.dart';
import 'package:getman/features/collections/presentation/widgets/spec_import_preview.dart';
import 'package:getman/features/collections/presentation/widgets/spec_import_source.dart';
import 'package:getman/l10n/l10n.dart';

typedef _SubmitImport = void Function(
  ImportResult result,
  bool Function() current,
  ValueChanged<bool> reply,
);

/// Multi-step importer for OpenAPI 3.x / Swagger 2.0 specs (JSON or YAML).
///
/// Step 1 picks a source (file / paste / URL) and parses the spec; step 2 shows
/// a selectable preview of the resulting collection tree plus an environment
/// summary, and commits the (pruned) [ImportResult] via [onImport].
///
/// Bloc-agnostic by design: the caller wires the blocs and reads the
/// [NetworkService]; this widget only needs the service (for URL fetch) and a
/// plain callback (see plan "Design decisions locked in" #5).
class SpecImportDialog extends StatefulWidget {
  const new({
    required this.networkService,
    required this.onImport,
    this.initialText,
    this.initialUrl,
    super.key,
  }) : _submit = null;

  const new _workspace({
    required this.networkService,
    required this.initialText,
    required this.initialUrl,
    required this._submit,
  }) : onImport = null;

  /// Used only by the URL source; `null` disables remote fetch.
  final String? initialText;
  final String? initialUrl;
  final NetworkService? networkService;

  /// Receives the final, selection-pruned [ImportResult] on Import.
  final void Function(ImportResult)? onImport;

  // A workspace may reject the proposed change in event order. Wait for
  // that decision before dismissing the editable preview, never for disk.
  final _SubmitImport? _submit;

  /// Opens the importer as a responsive dialog (centered modal or full-screen).
  static Future<void> show(
    BuildContext context, {
    required NetworkService? networkService,
    required void Function(ImportResult) onImport,
    String? initialText,
    String? initialUrl,
  }) {
    return showResponsiveDialog<void>(
      context,
      builder: (_) => SpecImportDialog(
        initialUrl: initialUrl,
        initialText: initialText,
        networkService: networkService,
        onImport: onImport,
      ),
    );
  }

  /// Keep the preview independent of the tree and environment save queues.
  static void openImporter(
    BuildContext context, {
    String? initialText,
    String? initialUrl,
  }) {
    final attempt = FileImportAttempt(context);
    final origin = CollectionActionOrigin.of(context);
    final network = context.read<NetworkService>();
    unawaited(
      showResponsiveDialog<void>(
        context,
        builder: (_) => SpecImportDialog._workspace(
          initialUrl: initialUrl,
          initialText: initialText,
          networkService: network,
          submit: (result, current, reply) {
            unawaited(
              importCollectionsWithFeedback(
                context,
                [result.root],
                origin: origin,
                canApply: () => current() && attempt.active,
                onAccepted: reply,
                operations: result.baselines,
                environments: result.environments,
                warning: result.warnings.firstOrNull,
              ),
            );
          },
        ),
      ),
    );
  }

  @override
  State<SpecImportDialog> createState() => _SpecImportDialogState();
}

class _SpecImportDialogState extends State<SpecImportDialog> {
  final TextEditingController _pasteController = TextEditingController();
  final TextEditingController _urlController = TextEditingController();

  SpecImportSource _source = SpecImportSource.file;
  ImportResult? _result;
  List<SpecDiagnostic> _diagnostics = const [];
  Set<String> _selected = <String>{};
  String? _error;
  int _generation = 0;
  bool _busy = false;
  bool _validateInitialText = false;

  @override
  void initState() {
    super.initState();
    final link = widget.initialUrl;
    if (link != null) {
      _source = SpecImportSource.url;
      if (isPublicSpecUrl(link)) _urlController.text = link;
      return;
    }
    final text = widget.initialText;
    if (text != null) {
      _source = SpecImportSource.paste;
      _pasteController.text = text;
      _validateInitialText = true;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_validateInitialText) {
      _validateInitialText = false;
      unawaited(_validate());
    }
  }

  @override
  void dispose() {
    _pasteController.dispose();
    _urlController.dispose();
    super.dispose();
  }

  // One generation spans file choice, fetch, decoding and parsing. A late
  // result cannot unlock or replace a newer operation, even after A → B → A.
  Future<void> _validate() async {
    if (_busy || _result != null) return;
    final generation = ++_generation;
    bool current() => mounted && generation == _generation;
    final strings = context.l10n;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final String text;
      switch (_source) {
        case SpecImportSource.file:
          final String? content;
          try {
            final file = await FilePicker.pickFile(
              type: FileType.custom,
              allowedExtensions: ['json', 'yaml', 'yml'],
            );
            if (file == null || !current()) return;
            content = await readPickedFile(file);
          } on Object {
            throw FormatException(strings.readFailed);
          }
          if (content == null) throw FormatException(strings.readFailed);
          text = content;
        case SpecImportSource.paste:
          text = _pasteController.text;
        case SpecImportSource.url:
          final service = widget.networkService;
          if (service == null) throw FormatException(strings.noFetch);
          final url = _urlController.text.trim();
          if (url.isEmpty) throw FormatException(strings.enterUrl);
          if (widget.initialUrl != null) {
            if (!isPublicSpecUrl(url)) {
              throw FormatException(strings.migrationLink);
            }
            try {
              text = await fetchPublicSpec(url);
            } on Object {
              throw FormatException(strings.migrationCors);
            }
          } else {
            try {
              text = (await service.request(url: url, method: 'GET')).body;
            } on Object {
              throw FormatException(strings.fetchFailed(strings.specFetchHint));
            }
          }
      }
      if (!current()) return;
      final parsed = text.length <= 64 * 1024
          ? _parseSpec(text)
          : await compute(_parseSpec, text, debugLabel: 'import.openApi');
      if (!current()) return;
      setState(() {
        _result = parsed.$1;
        _selected = parsed.$2;
        _diagnostics = parsed.$3;
      });
    } on SpecYamlException catch (error) {
      if (current()) setState(() => _error = specYamlMessage(strings, error));
    } on FormatException catch (e) {
      if (current()) setState(() => _error = e.message);
    } on Object {
      if (current()) {
        setState(() => _error = strings.importFailed(strings.workUnsupported));
      }
    } finally {
      if (current()) setState(() => _busy = false);
    }
  }

  void _setSource(SpecImportSource source) {
    if (source == _source) return;
    _source = source;
    _reset();
  }

  void _edited(String _) {
    if (_busy || _error != null) _reset();
  }

  /// Toggles every leaf id under [folder] on/off as a group.
  void _toggleFolder(CollectionNodeEntity folder, {required bool select}) {
    final ids = collectLeafIds(folder);
    setState(() {
      if (select) {
        _selected = {..._selected, ...ids};
      } else {
        _selected = {..._selected}..removeAll(ids);
      }
    });
  }

  void _toggleLeaf(String id, {required bool select}) {
    setState(() {
      _selected = {..._selected};
      if (select) {
        _selected.add(id);
      } else {
        _selected.remove(id);
      }
    });
  }

  void _import(ImportResult result) {
    if (!mounted || _busy || !identical(result, _result) || _selected.isEmpty) {
      return;
    }
    final route = ModalRoute.of(context);
    if (route == null || !route.isCurrent) return;
    final selected = applySelection(result, _selected);
    final submit = widget._submit;
    if (submit == null) {
      if (dismissCurrentDialog(context)) widget.onImport!(selected);
      return;
    }
    // _reset retires an old source and unlocks its controls. Each selection
    // change also replaces the set, even if it later has the same contents.
    final generation = _generation;
    final ids = _selected;
    bool current() =>
        mounted &&
        generation == _generation &&
        identical(ids, _selected) &&
        route.isCurrent;
    _busy = true;
    submit(selected, current, (accepted) {
      if (!mounted || generation != _generation) return;
      if (accepted) {
        // A newer dialog can open during the synchronous tree mutation.
        // Retire only this accepted preview, leaving its successor in place.
        if (route.isCurrent) {
          dismissCurrentDialog(context);
        } else if (route.isActive) {
          route.navigator?.removeRoute(route);
        }
      } else {
        _busy = false;
        if (current()) setState(() => _error = context.l10n.importRejected);
      }
    });
  }

  void _reset() {
    _generation++;
    setState(() {
      _busy = false;
      _diagnostics = const [];
      _result = null;
      _selected = <String>{};
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final result = _result;
    return ResponsiveDialogScaffold(
      title: Text(context.l10n.importSpec),
      content: SizedBox(
        width: layout.dialogWidth,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            // Before a successful parse, show the full source picker + input.
            // Afterwards, collapse to a compact "re-parse" row so the
            // selectable preview is the primary content.
            if (result == null)
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SpecImportSourceSelector(
                        source: _source,
                        onChanged: _setSource,
                      ),
                      SizedBox(height: layout.sectionSpacing),
                      if (widget.initialUrl != null &&
                          _source == SpecImportSource.url) ...[
                        Text(context.l10n.migrationLink),
                        ValueListenableBuilder(
                          valueListenable: _urlController,
                          builder: (_, value, _) => Text(value.text),
                        ),
                      ],
                      _buildSourceInput(context),
                      if (_error != null) ...[
                        SizedBox(height: layout.tabSpacing),
                        SpecImportErrorText(message: _error!),
                      ],
                    ],
                  ),
                ),
              )
            else ...[
              if (_error != null) SpecImportErrorText(message: _error!),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: _reset,
                  icon: const Icon(Icons.refresh),
                  label: Text(context.l10n.loadAnother),
                ),
              ),
              SizedBox(height: layout.tabSpacing),
              Flexible(
                child: SingleChildScrollView(
                  child: SpecImportPreview(
                    diagnostics: _diagnostics,
                    result: result,
                    selected: _selected,
                    onToggleFolder: _toggleFolder,
                    onToggleLeaf: _toggleLeaf,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => dismissCurrentDialog(context),
          child: Text(context.l10n.cancel),
        ),
        TextButton(
          onPressed: _selected.isEmpty || result == null
              ? null
              : () => _import(result),
          child: Text(context.l10n.importAction),
        ),
      ],
    );
  }

  Widget _buildSourceInput(BuildContext context) {
    switch (_source) {
      case SpecImportSource.file:
        return Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _busy ? null : _validate,
            icon: const Icon(Icons.file_open),
            label: Text(context.l10n.pickFile),
          ),
        );
      case SpecImportSource.paste:
        final layout = context.appLayout;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _pasteController,
              onChanged: _edited,
              minLines: 6,
              maxLines: 12,
              keyboardType: TextInputType.multiline,
              decoration: InputDecoration(hintText: context.l10n.pasteSpec),
            ),
            SizedBox(height: layout.tabSpacing),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: _busy ? null : _validate,
                child: Text(context.l10n.parse),
              ),
            ),
          ],
        );
      case SpecImportSource.url:
        final layout = context.appLayout;
        return Row(
          children: [
            Expanded(
              child: TextField(
                controller: _urlController,
                onChanged: _edited,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  hintText: 'https://example.com/openapi.json',
                ),
                onSubmitted: _busy ? null : (_) => _validate(),
              ),
            ),
            SizedBox(width: layout.tabSpacing),
            TextButton(
              onPressed: _busy ? null : _validate,
              child: Text(context.l10n.fetch),
            ),
          ],
        );
    }
  }
}

// Includes preview selection traversal so large specs do not walk twice on UI.
(ImportResult, Set<String>, List<SpecDiagnostic>) _parseSpec(String text) {
  final doc = loadSpec(text);
  final result = buildImport(normalizeSpec(doc));
  return (result, collectLeafIds(result.root), diagnoseSpec(doc));
}
