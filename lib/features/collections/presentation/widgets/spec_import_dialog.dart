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
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/core/utils/json_file_io.dart';
import 'package:getman/core/utils/openapi/collection_builder.dart';
import 'package:getman/core/utils/openapi/import_selection.dart';
import 'package:getman/core/utils/openapi/normalized_api.dart';
import 'package:getman/core/utils/openapi/public_spec.dart';
import 'package:getman/core/utils/openapi/spec_loader.dart';
import 'package:getman/core/utils/openapi/spec_normalizer.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/widgets/spec_import_preview.dart';
import 'package:getman/features/collections/presentation/widgets/spec_import_source.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_event.dart';
import 'package:getman/l10n/l10n.dart';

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
  });

  /// Used only by the URL source; `null` disables remote fetch.
  final String? initialText;
  final String? initialUrl;
  final NetworkService? networkService;

  /// Receives the final, selection-pruned [ImportResult] on Import.
  final void Function(ImportResult) onImport;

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

  /// Coordinator for the OpenAPI / Swagger importer. Reads both blocs +
  /// [NetworkService] here, captures the
  /// messenger before the dialog, then dispatches the import to both blocs on
  /// commit — no bloc→bloc coupling.
  static void openImporter(
    BuildContext context, {
    String? initialText,
    String? initialUrl,
  }) {
    final collectionsBloc = context.read<CollectionsBloc>();
    final environmentsBloc = context.read<EnvironmentsBloc>();
    final strings = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    unawaited(
      SpecImportDialog.show(
        context,
        initialUrl: initialUrl,
        initialText: initialText,
        networkService: context.read<NetworkService>(),
        onImport: (result) {
          collectionsBloc.add(
            ImportCollections([result.root], operations: result.baselines),
          );
          if (result.environments.isNotEmpty) {
            environmentsBloc.add(ImportEnvironments(result.environments));
          }
          showAppSnackBarVia(
            messenger,
            strings.importedCollection(result.root.name),
          );
          for (final w in result.warnings.take(1)) {
            // Surface the first warning so OAuth2/unsupported stays visible.
            showAppSnackBarVia(messenger, w);
          }
        },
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
  bool _fetching = false;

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
      unawaited(_parse(text));
    }
  }

  @override
  void dispose() {
    _pasteController.dispose();
    _urlController.dispose();
    super.dispose();
  }

  int _parseGeneration = 0;
  bool _parsing = false;

  Future<void> _parse(String text) async {
    if (_parsing) return;
    setState(() => _parsing = true);
    final generation = ++_parseGeneration;
    try {
      final parsed = text.length <= 64 * 1024
          ? _parseSpec(text)
          : await compute(_parseSpec, text, debugLabel: 'import.openApi');
      if (!mounted || generation != _parseGeneration) return;
      setState(() {
        _result = parsed.$1;
        _selected = parsed.$2;
        _diagnostics = parsed.$3;
        _error = null;
      });
    } on FormatException catch (e) {
      if (!mounted || generation != _parseGeneration) return;
      setState(() => _error = e.message);
    } on Object catch (e) {
      if (!mounted || generation != _parseGeneration) return;
      // A JSON-valid but type-wrong spec can throw TypeError out of the
      // normalizers — surface it instead of silently doing nothing.
      setState(() => _error = context.l10n.importFailed(e));
    } finally {
      if (mounted) setState(() => _parsing = false);
    }
  }

  Future<void> _pickFile() async {
    try {
      final result = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['json', 'yaml', 'yml'],
      );
      if (!mounted) return;
      if (result == null) return;
      final content = await readPickedFile(result);
      if (!mounted) return;
      if (content == null) {
        setState(() => _error = context.l10n.readFailed);
        return;
      }
      await _parse(content);
    } on Object catch (e) {
      if (!mounted) return; // an await may have thrown after CANCEL disposed us
      setState(() => _error = context.l10n.fileImportFailed(e));
    }
  }

  Future<void> _fetchUrl() async {
    final service = widget.networkService;
    if (service == null) {
      setState(() => _error = context.l10n.noFetch);
      return;
    }
    final url = _urlController.text.trim();
    if (url.isEmpty) {
      setState(() => _error = context.l10n.enterUrl);
      return;
    }
    if (widget.initialUrl != null) {
      if (!isPublicSpecUrl(url)) {
        setState(() => _error = context.l10n.migrationLink);
        return;
      }
      final generation = _parseGeneration;
      setState(() => _fetching = true);
      try {
        final content = await fetchPublicSpec(url);
        if (!mounted ||
            generation != _parseGeneration ||
            url != _urlController.text.trim()) {
          return;
        }
        await _parse(content);
      } on Object {
        if (mounted && generation == _parseGeneration) {
          setState(() => _error = context.l10n.migrationCors);
        }
      } finally {
        if (mounted) setState(() => _fetching = false);
      }
      return;
    }
    setState(() => _fetching = true);
    try {
      final response = await service.request(url: url, method: 'GET');
      if (!mounted) return;
      await _parse(response.body);
    } on Object catch (e) {
      if (!mounted) return; // CANCEL during a slow fetch disposes this State
      setState(() => _error = context.l10n.fetchFailed(e));
    } finally {
      if (mounted) setState(() => _fetching = false);
    }
  }

  void _setSource(SpecImportSource source) {
    if (source == _source) return;
    _parseGeneration++;
    setState(() => _source = source);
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

  void _import() {
    final result = _result;
    if (result == null || _selected.isEmpty || !mounted) return;
    Navigator.pop(context);
    widget.onImport(applySelection(result, _selected));
  }

  void _reset() {
    _parseGeneration++;
    setState(() {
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
          onPressed: () => Navigator.pop(context),
          child: Text(context.l10n.cancel),
        ),
        TextButton(
          onPressed: _selected.isEmpty ? null : _import,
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
            onPressed: _parsing ? null : _pickFile,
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
              minLines: 6,
              maxLines: 12,
              keyboardType: TextInputType.multiline,
              decoration: InputDecoration(hintText: context.l10n.pasteSpec),
            ),
            SizedBox(height: layout.tabSpacing),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: _parsing
                    ? null
                    : () => _parse(_pasteController.text),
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
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  hintText: 'https://example.com/openapi.json',
                ),
                onSubmitted: _fetching || _parsing ? null : (_) => _fetchUrl(),
              ),
            ),
            SizedBox(width: layout.tabSpacing),
            TextButton(
              onPressed: _fetching || _parsing ? null : _fetchUrl,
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
