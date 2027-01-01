// Detail editor for one environment: name field + KeyValueListEditor for
// variables with per-row secret toggles and B2 reorder/duplicate (duplicate
// key gets a unique '-copy' suffix and inherits the secret flag). Emits
// UpdateEnvironment on edit; blank-name edits are dropped, and losing focus
// reverts an emptied name. External snapshots reconcile with local edits
// awaiting their BLoC echo; clean fields follow committed changes.
//
// B2.4 order-significance note: the `equals:` handed to KeyValueListEditor is
// order-SIGNIFICANT (`_orderedVariablesEqual`, a key-order ListEquality
// layered on the plain content MapEquality) — mirrors headers_tab_view.dart's
// `_orderedHeadersEqual` fix (commit c66c211). A plain MapEquality doesn't
// care about key order, so didUpdateWidget's first (echo-suppression) branch
// could treat a pure reorder as "already emitted" and skip resyncing row
// controllers from the new order, purely by chance of timing — the second
// branch's `_sameDecodedOrder` layer already guards this independently, but
// this keeps both checks consistent instead of relying on only one of them.
// (EnvironmentsDialog's own `buildWhen` compares raw `List<EnvironmentEntity>`
// with `!=` — identity-based, so it is trivially always-true given the bloc's
// always-fresh lists; no gating bug there, unlike the headers case.)
import 'package:collection/collection.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/domain/entities/restricted_secret.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/key_value_list_editor.dart';
import 'package:getman/core/utils/equality.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/features/environments/domain/logic/environment_edit.dart';
import 'package:getman/features/environments/presentation/bloc/environments_bloc.dart';
import 'package:getman/features/environments/presentation/bloc/environments_event.dart';
import 'package:getman/features/environments/presentation/widgets/env_file_import.dart';
import 'package:getman/features/environments/presentation/widgets/secret_destinations.dart';
import 'package:getman/l10n/l10n.dart';

const ListEquality<String> _stringListEquality = ListEquality<String>();

/// Order-SIGNIFICANT map equality: same key/value content is not enough —
/// the key SEQUENCE must match too. Variable order is user-visible/editable
/// (drag reorder, B2) and `EnvironmentEntity.props` is order-significant
/// (Task 2B.2), so a pure reorder must compare unequal here too.
bool _orderedVariablesEqual(Map<String, String> a, Map<String, String> b) =>
    stringMapEquality.equals(a, b) &&
    _stringListEquality.equals(a.keys.toList(), b.keys.toList());

/// Detail editor for a single environment: name field + a key/value variable
/// editor with per-variable secret toggles. Emits UpdateEnvironment on change.
class EnvironmentEditor extends StatefulWidget {
  const new({required this.environment, super.key, this.onDraftChanged});
  final EnvironmentEntity environment;

  /// True while a variable edit cannot be saved in the environment map.
  final ValueChanged<bool>? onDraftChanged;

  @override
  State<EnvironmentEditor> createState() => _EnvironmentEditorState();
}

class _EnvironmentEditorState extends State<EnvironmentEditor> {
  late final TextEditingController _nameController;
  late final FocusNode _nameFocus;
  late EnvironmentEntity _draft;
  // A map cannot hold an unnamed row or a rename onto an existing key. Keep
  // feeding the editor its last unambiguous input while the live draft
  // continues to receive script captures.
  EnvironmentEntity? _conflictBase;
  bool get _hasConflict => _conflictBase != null;

  @override
  void initState() {
    super.initState();
    _draft = widget.environment;
    _nameController = TextEditingController(text: widget.environment.name);
    _nameFocus = FocusNode()..addListener(_onNameFocusChange);
  }

  @override
  void didUpdateWidget(EnvironmentEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    final incoming = widget.environment;
    if (incoming.id != oldWidget.environment.id) {
      _draft = incoming;
      _conflictBase = null;
      _nameController.text = incoming.name;
      return;
    }
    _reconcile(oldWidget.environment, incoming);
  }

  // Reconcile the latest committed snapshot with edits that have not yet
  // echoed through the BLoC. Unchanged fields always take the live value.
  void _reconcile(EnvironmentEntity before, EnvironmentEntity incoming) {
    final variables = {...incoming.variables};
    for (final key in before.variables.keys) {
      if (!_draft.variables.containsKey(key)) variables.remove(key);
    }
    for (final entry in _draft.variables.entries) {
      if (!before.variables.containsKey(entry.key) ||
          before.variables[entry.key] != entry.value) {
        variables[entry.key] = entry.value;
      }
    }
    final secrets = {...incoming.secretKeys}
      ..removeAll(before.secretKeys.difference(_draft.secretKeys))
      ..addAll(_draft.secretEditsSince(before));
    // Reassigning identical text clears the selection and IME composition.
    if (incoming.name != before.name && _nameController.text == before.name) {
      _nameController.text = incoming.name;
    }
    final localOrderChanged = !_stringListEquality.equals(
      before.variables.keys.toList(),
      _draft.variables.keys.toList(),
    );
    final ordered = localOrderChanged
        ? <String, String>{
            for (final key in _draft.variables.keys)
              if (variables.containsKey(key)) key: variables[key]!,
            for (final entry in variables.entries)
              if (!_draft.variables.containsKey(entry.key))
                entry.key: entry.value,
          }
        : variables;
    _draft = incoming.copyWith(
      restricted:
          const MapEquality<String, RestrictedSecret>().equals(
            before.restricted,
            _draft.restricted,
          )
          ? incoming.restricted
          : _draft.restricted,
      variables: ordered,
      secretKeys: secrets.intersection(variables.keys.toSet()),
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    _nameFocus.dispose();
    super.dispose();
  }

  // Creation forbids empty names (via NamePromptDialog) — renaming to blank
  // must not persist a blank row either, so a purely-whitespace value is
  // never dispatched.
  void _onNameChanged(String value) {
    if (value.trim().isEmpty) return;
    _emit();
  }

  // Since an empty name is never dispatched, `widget.environment.name` is
  // always the last real persisted name — reverting to it on blur is exactly
  // "undo this abandoned edit", no extra state needed.
  void _onNameFocusChange() {
    if (_nameFocus.hasFocus) return;
    if (_nameController.text.trim().isEmpty) {
      _nameController.text = widget.environment.name;
    }
  }

  void _emit({
    Map<String, String>? variables,
    Set<String>? secretKeys,
    Map<String, RestrictedSecret>? restricted,
  }) {
    if ((variables ?? _draft.variables).keys.any(
      (restricted ?? _draft.restricted).containsKey,
    )) {
      showAppSnackBar(context, context.l10n.destinationConflict);
      return;
    }
    // Two edits can arrive before the widget has rebuilt. Use the exact
    // previous draft so even a quick edit followed by a revert is preserved.
    final previous = _draft;
    final updated = previous.copyWith(
      restricted: restricted,
      name: _nameController.text.trim().isEmpty
          ? _draft.name
          : _nameController.text,
      variables: variables ?? _draft.variables,
      secretKeys: secretKeys ?? _draft.secretKeys,
    );
    setState(() => _draft = updated);
    context.read<EnvironmentsBloc>().add(
      UpdateEnvironment(updated, previous: previous),
    );
  }

  // Check the same live snapshot for a newly occupied name and for edits
  // to the original row. A capture can precede the next BlocBuilder frame.
  EnvironmentEntity get _latest {
    final live = context
        .read<EnvironmentsBloc>()
        .state
        .environments
        .firstWhereOrNull((row) => row.id == _draft.id);
    return live == null || identical(live, widget.environment) ? _draft : live;
  }

  Map<String, String?> _unavailableNames() {
    final visible = _conflictBase;
    if (visible == null && _draft.restricted.isEmpty) return const {};
    final latest = visible == null ? _draft : _latest;
    return {
      for (final key in latest.restricted.keys) key: null,
      // If A is being renamed to B, a capture replacing B must not
      // reject the insertion while still committing the deletion of A.
      if (visible != null)
        for (final entry in latest.variables.entries)
          if (visible.variables[entry.key] != entry.value ||
              visible.secretKeys.contains(entry.key) !=
                  latest.secretKeys.contains(entry.key))
            entry.key: visible.variables[entry.key],
    };
  }

  void _editVariables(Map<String, String> variables, Set<String> secrets) {
    final base = _conflictBase;
    if (base == null) {
      _emit(variables: variables, secretKeys: secrets);
      return;
    }
    final latest = _latest;
    if (!identical(latest, _draft)) _reconcile(widget.environment, latest);
    setState(() => _conflictBase = null);
    final input = base.copyWith(variables: variables, secretKeys: secrets);
    // As with a deferred save, a newer value or lock on the same key wins.
    final merged = mergeEnvironmentEdit(
      current: _draft,
      previous: base,
      environment: input,
      retrying: input,
    );
    if (merged == _draft) return;
    _emit(variables: merged.variables, secretKeys: merged.secretKeys);
  }

  // B2: position IS the operation for these two — index-based by design.
  // Indices arrive in decoded-row space from KeyValueListEditor and are
  // range-guarded against the persisted map.
  void _reorderVariable(int oldIndex, int newIndex) {
    if (_hasConflict) return;
    final entries = _draft.variables.entries.toList();
    if (oldIndex < 0 || oldIndex >= entries.length) return;
    final entry = entries.removeAt(oldIndex);
    entries.insert(newIndex.clamp(0, entries.length), entry);
    _emit(variables: Map.fromEntries(entries));
  }

  void _duplicateVariable(int index) {
    if (_hasConflict) return;
    final variables = _draft.variables;
    final entries = variables.entries.toList();
    if (index < 0 || index >= entries.length) return;
    final source = entries[index];
    // Map keys are unique — suffix the copy until it doesn't collide.
    var key = '${source.key}-copy';
    while (variables.containsKey(key) || _draft.restricted.containsKey(key)) {
      // Bounded suffix growth (duplicates are rare, keys stay short) — not
      // the append-in-a-loop shape use_string_buffers targets.
      // ignore: use_string_buffers
      key = '$key-copy';
    }
    entries.insert(index + 1, MapEntry(key, source.value));
    final secrets = _draft.secretKeys;
    _emit(
      variables: Map.fromEntries(entries),
      // A copy of a secret variable is itself secret — it must not render
      // unmasked just because it was duplicated.
      secretKeys: secrets.contains(source.key) ? {...secrets, key} : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final theme = Theme.of(context);
    final visible = _conflictBase ?? _draft;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const ValueKey('env_name_field'),
          controller: _nameController,
          focusNode: _nameFocus,
          decoration: InputDecoration(labelText: context.l10n.name),
          style: TextStyle(
            fontSize: layout.fontSizeTitle,
            fontWeight: context.appTypography.titleWeight,
          ),
          onChanged: _onNameChanged,
        ),
        SizedBox(height: layout.sectionSpacing),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Text(
                context.l10n.variables,
                style: TextStyle(
                  fontSize: layout.fontSizeNormal,
                  fontWeight: context.appTypography.titleWeight,
                  color: theme.colorScheme.onSurface,
                ),
              ),
            ),
            Flexible(
              flex: 2,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_draft.secretKeys.isNotEmpty ||
                      _draft.restricted.isNotEmpty)
                    IconButton(
                      tooltip: context.l10n.secretDestinations,
                      key: const ValueKey('secret_destinations'),
                      icon: Icon(
                        _draft.restricted.isEmpty
                            ? Icons.shield_outlined
                            : Icons.shield,
                      ),
                      onPressed: _hasConflict
                          ? null
                          : () async {
                              if (_hasConflict) return;
                              final before = _draft;
                              final result = await editDestinations(
                                context,
                                before,
                              );
                              if (!context.mounted || result == null) return;
                              if (_hasConflict || before != _draft) {
                                showAppSnackBar(
                                  context,
                                  context.l10n.destinationConflict,
                                );
                                return;
                              }
                              _emit(
                                variables: result.variables,
                                secretKeys: result.secretKeys,
                                restricted: result.restricted,
                              );
                            },
                    ),
                  Flexible(
                    child: EnvFileImportButton(
                      environment: _draft,
                      enabled: !_hasConflict,
                      onImport: (updates) => _emit(
                        variables: {..._draft.variables, ...updates},
                        secretKeys: {..._draft.secretKeys, ...updates.keys},
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        SizedBox(height: layout.tabSpacing),
        Expanded(
          child: KeyValueListEditor<Map<String, String>>(
            key: ValueKey(_draft.id),
            items: visible.variables,
            unavailableNames: _unavailableNames,
            requireVariableNames: true,
            onVariableConflictChanged: (conflict) {
              // A valid edit follows the false notification synchronously.
              if (conflict) setState(() => _conflictBase = _draft);
              widget.onDraftChanged?.call(conflict);
            },
            fieldPrefix: 'env_var',
            decode: (variables) => [
              for (final e in variables.entries) (e.key, e.value),
            ],
            encode: (rows) => {
              for (final (key, value) in rows)
                if (key.trim().isNotEmpty) key.trim(): value,
            },
            equals: _orderedVariablesEqual,
            secretKeys: visible.secretKeys,
            onVariablesChanged: _editVariables,
            onReorder: _reorderVariable,
            onDuplicate: _duplicateVariable,
          ),
        ),
      ],
    );
  }
}
