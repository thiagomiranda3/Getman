// Generic editable key/value row list backing params (ordered list),
// headers (map), and environment variables (map) — the canonical type is
// supplied via decode/encode/equals codecs so all three share this one
// editor.
//
// Gotchas: never bypass with a bespoke row editor — _lastEmitted
// echo-suppression is what keeps focus and half-typed text alive across the
// BLoC round-trip (a matching echo does NOT reset the row controllers).
// Environment and collection variables use onVariablesChanged to commit
// the rows and their locks together, even during a partial rename.
// The optional checkbox column reads rowEnabled for ordered parameters
// or disabledKeys for headers. Flags are seeded on every
// controller rebuild and tracked internally between rebuilds so they follow
// rows through deletes. Header flags can change without a text edit and
// are refreshed by key. The insertion row reserves the same slots without
// painting or announcing inert controls. A value-first draft can be deleted.
// Optional onReorder/onDuplicate (B2) add a drag handle + duplicate button.
// On a parked row only the checkbox and delete stay live.
//
// Enabled-subsequence pre-move (2B.3 review fix): on drop, _handleReorder
// locally repositions its row controllers BEFORE calling the host — but only
// within the enabled-row subsequence (_repositionWithinEnabledRows); disabled
// (e.g. parked) rows stay pinned at their absolute slot. A flat/naive
// pre-move (moving whatever was dragged straight to the drop slot,
// disabled rows included) caused a PERSISTENT visual desync: when an enabled
// row's drag crossed only disabled/parked rows (no net enabled-order
// change), the naive pre-move still visually reordered the rows, but hosts
// that virtually exclude disabled rows from their reorder space (params'
// parked rows ride outside the URL sequence) correctly treated it as a
// no-op — and a genuine no-op dispatch (byte-identical entity) makes
// Bloc.emit suppress the state entirely, so didUpdateWidget never runs to
// correct the wrong visual order. Scoping the pre-move to the enabled
// subsequence fixes this at the source: when the enabled sequence's relative
// order doesn't change, this method computes zero movement, so nothing
// diverges in the first place. didUpdateWidget's existing equals-based
// resync (see _sameDecodedOrder below) remains a second line of defense for
// any case the pre-move doesn't cover (e.g. an external replace) — the two
// mechanisms agree by construction, since both ultimately mirror the host's
// own display-index composition.
//
// External changes reuse controllers for identical rows in occurrence order.
// This retains selection, focus and composing text while a sibling changes.
// Cleared keys and an unfinished value in the trailing draft are local to
// this editor. Never drop them just because the codec omits keyless rows.
// A genuinely replaced value gets a fresh controller and reveal state.
//
// Host indexing is host-parameterized (KeyValueHostIndexing): map-backed
// hosts collapse duplicate keys — the map entry's POSITION comes from the
// FIRST occurrence, its VALUE from the last (Dart map-literal semantics) —
// and the env editor's encode also trims keys, so translating editor→host
// indices by skipping only empty-key rows goes off by one as soon as a
// duplicate-key (or, for env, whitespace-key) row is alive above the
// operated row (echo suppression keeps such rows alive on purpose).
// _hostIndexFor therefore counts map-host rows through the host's own codec
// (decode(encode(prefix)).length — first-occurrence + canonicalization for
// free); `auto` infers map hosts from the runtime type of items, so list
// hosts (params) keep the original every-non-empty-key-counts rule.
import 'package:flutter/foundation.dart' show kIsWeb, setEquals;
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/core/ui/widgets/key_value_editor_row.dart';
import 'package:getman/core/ui/widgets/variable_highlight_controller.dart';
import 'package:getman/core/utils/layered_variable_context.dart';
import 'package:getman/l10n/l10n.dart';

/// How [KeyValueListEditor] translates its own row indices into the host's
/// canonical row indices for [KeyValueListEditor.onReorder],
/// [KeyValueListEditor.onDuplicate] and [KeyValueListEditor.onToggleEnabled]
/// (see `_hostIndexFor`). Host-parameterized because list- and map-backed
/// hosts disagree on which editor rows exist canonically.
enum KeyValueHostIndexing {
  /// Infer from the runtime type of [KeyValueListEditor.items]: `Map`-backed
  /// items get [map], everything else gets [list]. The default — it selects
  /// exactly the right semantics for every current host (params →
  /// `List<ParamRow>` → [list]; headers / env vars / collection vars →
  /// `Map<String, String>` → [map]) without any host wiring.
  ///
  /// Host wiring note (later task): hosts may pin this explicitly —
  /// `params_tab_view.dart` → [list]; `headers_tab_view.dart`,
  /// `environment_editor.dart`, `collection_variables_dialog.dart` → [map].
  /// Until then [auto]'s inference already yields those values.
  auto,

  /// List-backed host (params): every non-empty-key row is one host row,
  /// duplicate keys included (duplicates are legal in a query string).
  /// Matches the original empty-key-skipping translation exactly.
  list,

  /// Insertion-ordered-map-backed host (headers / env vars): encode collapses
  /// duplicate keys into a single entry whose POSITION is the first
  /// occurrence's and whose VALUE is the last occurrence's (Dart map-literal
  /// semantics), so a row counts for host indexing iff it is encode-visible
  /// AND the first occurrence of its canonical key. Both properties are
  /// derived through the host's own [KeyValueListEditor.encode]/
  /// [KeyValueListEditor.decode] codec rather than re-implemented, so
  /// per-host key canonicalization (the env editor trims keys in encode)
  /// comes along for free. Requires `encode` to be a pure function of the
  /// rows it is given — true for every map host; params' encode is not
  /// (it re-attaches parked rows), which is why [list] never counts through
  /// the codec.
  map,
}

/// Optional view-local edits for a request editor that can be unmounted.
/// No controllers, variable values or resolved text cross that boundary.
final class KeyValueListDraft {
  List<
    ({int index, TextEditingValue key, TextEditingValue value, bool enabled})
  >
  _local = const [];
  Map<String, String>? _projection;
  TextEditingValue? _trailing;

  /// Check the ordered header projection while the row editor is away.
  /// A replacement invalidates only repeated names, never unnamed input.
  void reconcile<T extends Object>(T items, bool Function(T, T) equals) {
    final Object? previous = _projection;
    if (previous == null || previous is T && equals(previous, items)) return;
    _projection = null;
    _local.removeWhere((row) => row.key.text.isNotEmpty);
  }
}

/// Generic editable key/value row list backing the params, headers, and
/// environment-variable editors. The canonical value type [T] (ordered list,
/// map, …) is supplied via a codec:
///
/// - [decode] turns [items] into ordered (key, value) rows;
/// - [encode] turns the current rows back into a [T] for [onChanged];
/// - [equals] compares two [T]s in canonical space.
///
/// Echo suppression: when the parent echoes back exactly what this editor
/// just emitted (the usual BLoC round-trip), the text controllers are NOT
/// rebuilt — that keeps focus and half-typed state alive. Only a genuinely
/// external change reconciles rows. Unchanged fields keep their controllers.
class KeyValueListEditor<T extends Object> extends StatefulWidget {
  const new({
    required this.items,
    required this.decode,
    required this.encode,
    required this.equals,
    super.key,
    this.shrinkWrap = false,
    this.scrollController,
    this.draft,
    this.recentValues,
    this.supportsRecentValues,
    this.secretKeys,
    this.onChanged,
    this.onVariablesChanged,
    this.onVariableConflictChanged,
    this.requireVariableNames = false,
    this.variableContext,
    this.fieldPrefix,
    this.rowEnabled,
    this.disabledKeys,
    this.onToggleEnabled,
    this.disabledRowsReadOnly = false,
    this.onReorder,
    this.onDuplicate,
    this.onDeleteRow,
    this.unavailableNames,
    this.hostIndexing = KeyValueHostIndexing.auto,
  }) : assert(
         secretKeys == null
             ? onChanged != null && onVariablesChanged == null
             : onChanged == null && onVariablesChanged != null,
         'Variable rows must report their values and secret flags together.',
       ),
       assert(
         rowEnabled == null || disabledKeys == null,
         'Use either row positions or disabled keys to toggle entries.',
       );

  /// Size the editor to the visible rows in a bounded dialog.
  final bool shrinkWrap;
  final ScrollController? scrollController;
  final KeyValueListDraft? draft;
  final bool Function(String key)? supportsRecentValues;
  final List<String> Function(String key)? recentValues;
  final T items;
  final ValueChanged<T>? onChanged;
  final List<(String, String)> Function(T items) decode;
  final T Function(List<(String, String)> rows) encode;
  final bool Function(T a, T b) equals;

  /// Names flagged secret. When non-null, each row shows a lock toggle and
  /// secret rows obscure their value (with a reveal toggle). Null (the default,
  /// used by params/headers) disables all secret affordances.
  final Set<String>? secretKeys;

  /// Replaces [onChanged] for variables. A renamed secret must never be
  /// delivered to a host separately from its new lock.
  final void Function(T items, Set<String> secrets)? onVariablesChanged;

  /// Map-backed variables cannot represent two equal names. Keep both
  /// editable, notify the host and resume publishing once they are unique.
  final ValueChanged<bool>? onVariableConflictChanged;

  /// A live environment must not interpret clearing a name as deletion.
  /// Keep unnamed edits local just like duplicates until corrected or
  /// explicitly deleted. The unused trailing row does not need a name.
  final bool requireVariableNames;

  /// When non-null, value fields highlight `{{var}}` tokens, show a hover
  /// popover resolving them, and offer autocomplete suggestions from the
  /// layered (env + collection + dynamic) variable context. Params and headers
  /// pass a context (highlighting enabled); the env editor and other consumers
  /// pass null, leaving value fields as plain text. Note: this is unrelated to
  /// [secretKeys], which toggles per-row secret obscuring in the env editor.
  final LayeredVariableContext? variableContext;

  /// When set, each cell wraps its [TextField] with a positional
  /// `ValueKey('<prefix>_key_<index>')` / `ValueKey('<prefix>_val_<index>')` so
  /// E2E tests can target a specific row in a specific editor (params/headers/
  /// env vars all use this widget). Null omits the location keys.
  final String? fieldPrefix;

  /// Seed-time enabled flag per decoded row index. When this and
  /// [onToggleEnabled] are both non-null data rows show a checkbox. The
  /// insertion row reserves its space. Flags are re-seeded
  /// from this callback whenever the controllers are rebuilt from [items];
  /// between rebuilds the editor tracks them itself (toggle flips, delete
  /// removes, new rows default to enabled) so they stay aligned with rows.
  final bool Function(int index)? rowEnabled;

  /// A keyed mask for map editors such as HTTP headers. The host can
  /// change this independently of [items]. A keyless row stays local.
  final Set<String>? disabledKeys;

  /// Called after a checkbox toggle with the row's display index, its current
  /// key/value text, and the new enabled state. The host owns canonical state
  /// (URL park/unpark, disabled-header-key set) and echoes it back via
  /// [items]. Positional `enabled` matches the natural (index, key, value,
  /// enabled) call-site shape this contract is built around (see task brief).
  final void Function(int index, String key, String value, bool enabled)?
  onToggleEnabled;

  /// When true, rows whose checkbox is off render read-only (params: parked
  /// rows live outside the URL, so a free-text edit has nowhere to go).
  /// Headers leave this false — disabled header rows stay editable.
  final bool disabledRowsReadOnly;

  /// When non-null, each enabled data row can use its
  /// drag handle ([ReorderableDragStartListener] — immediate, desktop
  /// friendly, no long-press) and rows can be reordered. Called with
  /// (oldIndex, newIndex) in decoded-row space AFTER the editor has moved
  /// its own row controllers; the host must apply the same move to its
  /// canonical value (list order / insertion-ordered map) and emit it.
  /// The editor translates its own row indices into decoded space first
  /// (skipping rows the host's canonical value doesn't contain — empty-key
  /// rows for every host, plus collapsed duplicate-key rows for map hosts —
  /// which the echo-suppressed editor keeps alive) — see `_hostIndexFor`
  /// and [hostIndexing].
  final void Function(int oldIndex, int newIndex)? onReorder;

  /// When non-null, each enabled data row can use its
  /// duplicate button next to delete. Called with the source row index; the
  /// editor inserts nothing itself — the host inserts the copy below
  /// (params: exact copy; map-backed hosts: a '-copy'-suffixed key) and the
  /// new items arrive as an external change.
  final void Function(int index)? onDuplicate;

  /// Optional host-owned deletion. A real request row needs its raw URL,
  /// disabled state and tab identity, which the editor cannot reconstruct.
  /// Unnamed drafts and shadowed headers are local to this editor.
  final void Function(int index, String key)? onDeleteRow;

  /// Read reserved names at edit and Undo time. Null blocks any use. If
  /// a capture changed a visible row, only its original value and lock
  /// may pass through for the host to merge with the new snapshot.
  final Map<String, String?> Function()? unavailableNames;

  /// Editor-row → host-row index translation semantics for [onReorder],
  /// [onDuplicate] and [onToggleEnabled] — see [KeyValueHostIndexing].
  /// Defaults to [KeyValueHostIndexing.auto], which infers
  /// [KeyValueHostIndexing.list] vs [KeyValueHostIndexing.map] from the
  /// runtime type of [items]; no current host needs to pass this
  /// explicitly (see the wiring note on [KeyValueHostIndexing.auto]).
  final KeyValueHostIndexing hostIndexing;

  @override
  State<KeyValueListEditor<T>> createState() => _KeyValueListEditorState<T>();
}

class _KeyValueListEditorState<T extends Object>
    extends State<KeyValueListEditor<T>> {
  late List<TextEditingController> _keyControllers;
  late List<TextEditingController> _valControllers;
  late List<bool> _rowEnabledFlags;
  // A stored nameless header or parked parameter owns a host slot.
  // Do not confuse it with a cleared key or the empty insertion row.
  final _unnamedInHost = <TextEditingController>{};
  bool _localDraft(TextEditingController row) =>
      row.text.isEmpty && !_unnamedInHost.contains(row);

  void _trackDecodedName(TextEditingController row) {
    if (row.text.isEmpty && widget.onDeleteRow != null) {
      _unnamedInHost.add(row);
    }
  }

  T? _lastEmitted;
  bool _pendingRowAction = false;
  bool _variableConflict = false;
  final Object _undoOwner = Object();
  ScaffoldMessengerState? _undoMessenger;

  bool _requiresName(int index) =>
      widget.requireVariableNames &&
      (index != _keyControllers.length - 1 ||
          _valControllers[index].text.isNotEmpty);

  Set<String> get _conflictingNames {
    final conflicts = <String>{};
    final secretKeys = widget.secretKeys;
    if (secretKeys != null) {
      final names = <String>{};
      final reserved =
          widget.unavailableNames?.call() ?? const <String, String?>{};
      bool replaced(int index, String name) =>
          reserved.containsKey(name) &&
          (reserved[name] != _valControllers[index].text ||
              secretKeys.contains(name) !=
                  _locked.contains(_keyControllers[index]));
      for (var i = 0; i < _keyControllers.length; i++) {
        final name = _keyControllers[i].text.trim();
        if (name.isEmpty
            ? _requiresName(i)
            : !names.add(name) || replaced(i, name)) {
          conflicts.add(name);
        }
      }
    }
    return conflicts;
  }

  // A key may be blank or the same as a neighbor while typing. A lock
  // belongs to its row until the user explicitly removes it. Persist only
  // the projection onto actual variable names, just like the host codec.
  Set<TextEditingController> _locked = {};

  Set<String> get _lockedNames => {
    for (final row in _locked)
      if (row.text.trim().isNotEmpty) row.text.trim(),
  };

  void _syncLocks() {
    final names = widget.secretKeys;
    if (names == null) {
      _locked.clear();
      return;
    }
    _locked = {
      for (final row in _keyControllers)
        if (names.contains(row.text) ||
            names.contains(row.text.trim()) ||
            (row.text.trim().isEmpty && _locked.contains(row)))
          row,
    };
  }

  @override
  void initState() {
    super.initState();
    _initControllers(widget.decode(widget.items));
    _syncLocks();
  }

  TextEditingController _newValueController(String value) {
    return widget.variableContext != null
        ? VariableHighlightController(text: value)
        : TextEditingController(text: value);
  }

  bool _enabled(int index, String key) =>
      widget.rowEnabled?.call(index) ??
      !(widget.disabledKeys?.contains(key) ?? false);

  // Headers collapse equal names into one slot with the last value. Keep
  // all occurrences of a repeated name, including the displaced first value.
  Set<String> _repeatedNames(int last) {
    final seen = <String>{};
    final repeated = <String>{};
    for (var i = 0; i < last; i++) {
      final key = _keyControllers[i].text;
      if (key.isNotEmpty && !seen.add(key)) repeated.add(key);
    }
    return repeated;
  }

  // Save only rows not represented by the model. Deactivation runs
  // before a replacement editor mounts at the phone breakpoint. Dispose
  // runs too late. A new input connection cannot reuse the old IME session.
  @override
  void deactivate() {
    final draft = widget.draft;
    if (draft != null && widget.secretKeys == null) {
      final last = _keyControllers.length - 1;
      // Imported data can already contain an empty name. Never duplicate
      // such a row or revive it after the model removes it.
      final items = _lastEmitted ?? widget.items;
      var repeated = const <String>{};
      draft._projection = null;
      if (items is Map<String, String> &&
          _useMapHostIndexing &&
          last > items.length) {
        repeated = _repeatedNames(last);
        if (repeated.isNotEmpty) draft._projection = items;
      }
      draft._local = [
        for (var i = 0; i < last; i++)
          if (repeated.contains(_keyControllers[i].text) ||
              _localDraft(_keyControllers[i]))
            (
              index: i,
              key: _keyControllers[i].value,
              value: _valControllers[i].value,
              enabled: _rowEnabledFlags[i],
            ),
      ];
      final value = _valControllers.last.value;
      draft._trailing = value.text.isEmpty ? null : value;
    }
    super.deactivate();
  }

  void _initControllers(List<(String, String)> canonical) {
    final draft = widget.secretKeys == null ? widget.draft : null;
    // An edit or reorder in Bulk wins. If only the mask changed, keep
    // the local text and use the current enabled flag for each name.
    draft?.reconcile(widget.items, widget.equals);
    var rows = canonical;
    if (draft != null && draft._projection != null) {
      final repeated = {
        for (final row in draft._local)
          if (row.key.text.isNotEmpty) row.key.text,
      };
      rows = [
        for (final row in canonical)
          if (!repeated.contains(row.$1)) row,
      ];
    }
    _keyControllers = [];
    _valControllers = [];
    _rowEnabledFlags = [];
    var next = 0;
    void appendRow() {
      final (key, value) = rows[next];
      _keyControllers.add(TextEditingController(text: key));
      _valControllers.add(_newValueController(value));
      _rowEnabledFlags.add(_enabled(next, key));
      _trackDecodedName(_keyControllers.last);
      next++;
    }

    if (draft != null) {
      for (final row in draft._local) {
        final key = row.key.text;
        while (next < rows.length && _keyControllers.length < row.index) {
          appendRow();
        }
        _keyControllers.add(
          TextEditingController.fromValue(
            row.key.copyWith(composing: TextRange.empty),
          ),
        );
        _valControllers.add(
          _newValueController('')
            ..value = row.value.copyWith(composing: TextRange.empty),
        );
        _rowEnabledFlags.add(key.isEmpty ? row.enabled : _enabled(next, key));
      }
      draft
        .._projection = null
        .._local = const [];
    }
    while (next < rows.length) {
      appendRow();
    }
    _addEmptyRow();
    if (draft?._trailing case final value?) {
      _valControllers.last.value = value.copyWith(composing: TextRange.empty);
      draft!._trailing = null;
    }
  }

  void _addEmptyRow() {
    _keyControllers.add(TextEditingController());
    _valControllers.add(_newValueController(''));
    _rowEnabledFlags.add(true);
  }

  @override
  void didUpdateWidget(KeyValueListEditor<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    final lastEmitted = _lastEmitted;
    // Multiple edits and a restore can collapse into a single frame. When
    // the controllers changed, compare against their latest output even if
    // the incoming items equal the previous frame's.
    final sameRows = lastEmitted != null
        ? widget.equals(widget.items, lastEmitted)
        : widget.equals(widget.items, oldWidget.items) &&
              _sameDecodedOrder(widget.items, oldWidget.items);
    _lastEmitted = null;
    final rowAction = _pendingRowAction;
    _pendingRowAction = false;
    if (sameRows && !rowAction) {
      // Host echoes can temporarily collapse two names into one. Never
      // transfer that lock to the other row when the user keeps typing.
      if (!setEquals(oldWidget.secretKeys, widget.secretKeys) &&
          !setEquals(_lockedNames, widget.secretKeys)) {
        _syncLocks();
      }
      // A restore can change the header mask without changing any text.
      // Also resync a newly named draft whose old key was disabled. Never
      // use the display index here: empty and duplicate rows are local.
      final disabled = widget.disabledKeys;
      if (disabled != null) {
        for (var i = 0; i < _keyControllers.length - 1; i++) {
          final key = _keyControllers[i].text;
          if (key.isNotEmpty) _rowEnabledFlags[i] = !disabled.contains(key);
        }
      }
      return;
    }
    _reconcile(widget.decode(widget.items));
    _syncLocks();
  }

  /// Pair each new row with at most one previous row. Duplicate parameters
  /// have independent controllers. A changed value must not inherit the
  /// previous selection, IME buffer or the visibility of a secret.
  void _reconcile(List<(String, String)> rows) {
    final keys = _keyControllers;
    final values = _valControllers;
    final enabled = _rowEnabledFlags;
    final trailing = keys.length - 1;
    final available = <(String, String), List<int>>{};
    final drafts = <int>[];
    for (var i = trailing - 1; i >= 0; i--) {
      final key = keys[i].text;
      if (_localDraft(keys[i])) {
        drafts.add(i);
      } else {
        (available[(key, values[i].text)] ??= []).add(i);
      }
    }

    _unnamedInHost.clear();
    _keyControllers = [];
    _valControllers = [];
    _rowEnabledFlags = [];
    void reuse(int index, bool active) {
      _keyControllers.add(keys[index]);
      _valControllers.add(values[index]);
      _rowEnabledFlags.add(active);
    }

    var next = 0;
    while (next < rows.length || drafts.isNotEmpty) {
      // Keep local drafts in place, clamping them before the final blank
      // if the host has removed one or more preceding rows.
      if (drafts.isNotEmpty &&
          (drafts.last <= _keyControllers.length || next == rows.length)) {
        final index = drafts.removeLast();
        reuse(index, enabled[index]);
        continue;
      }
      final row = rows[next];
      final active = _enabled(next, row.$1);
      final matches = available[row];
      if (matches != null && matches.isNotEmpty) {
        reuse(matches.removeLast(), active);
      } else {
        _keyControllers.add(TextEditingController(text: row.$1));
        _valControllers.add(_newValueController(row.$2));
        _rowEnabledFlags.add(active);
      }
      _trackDecodedName(_keyControllers.last);
      next++;
    }
    reuse(trailing, true);
    for (final unmatched in available.values) {
      for (final i in unmatched) {
        keys[i].dispose();
        values[i].dispose();
      }
    }
  }

  /// Stricter than `widget.equals`: true only when [a] and [b] decode to
  /// exactly the same rows in the exact same order. Layered on top of (never
  /// replacing) `widget.equals` so a genuine reorder is never missed even
  /// when the caller's own `equals` is order-insensitive (map-backed hosts —
  /// headers/env vars — pass a plain `MapEquality`, which by design doesn't
  /// care about key order). A second line of defense alongside the file
  /// header's "enabled-subsequence pre-move" — the two mechanisms agree by
  /// construction.
  bool _sameDecodedOrder(T a, T b) {
    final rowsA = widget.decode(a);
    final rowsB = widget.decode(b);
    if (rowsA.length != rowsB.length) return false;
    for (var i = 0; i < rowsA.length; i++) {
      if (rowsA[i] != rowsB[i]) return false;
    }
    return true;
  }

  void _disposeControllers() {
    for (final c in _keyControllers) {
      c.dispose();
    }
    for (final c in _valControllers) {
      c.dispose();
    }
  }

  @override
  void dispose() {
    if (_undoMessenger case final messenger?) {
      dismissAppAction(messenger, _undoOwner);
    }
    _disposeControllers();
    super.dispose();
  }

  // Only request hosts have decoded nameless rows. Keep their original
  // slots, while drafts (including the value-first insertion row) never
  // enter a request codec or compete with a stored empty map key.
  List<(String, String)> _rowsForHost(int endExclusive) => [
    for (var i = 0; i < endExclusive; i++)
      if (widget.onDeleteRow == null || !_localDraft(_keyControllers[i]))
        (_keyControllers[i].text, _valControllers[i].text),
  ];

  void _emit() {
    final report = widget.onVariableConflictChanged;
    if (report != null) {
      final conflict = _conflictingNames.isNotEmpty;
      if (conflict != _variableConflict) {
        _variableConflict = conflict;
        report(conflict);
      }
      if (conflict) {
        // Keep each row's original lock even as the shared name changes.
        setState(() {});
        return;
      }
    }
    // Once the user names an imported row, clearing it again creates an
    // ordinary draft. Editing a sibling must never demote the stored row.
    _unnamedInHost.removeWhere((row) => row.text.isNotEmpty);
    final value = widget.encode(_rowsForHost(_keyControllers.length));
    _lastEmitted = value;
    final variables = widget.onVariablesChanged;
    if (variables != null) {
      variables(value, _lockedNames);
    } else {
      widget.onChanged!(value);
    }
  }

  // Resolve by controller. A second click before the next frame must not
  // delete the row which has just moved into this one's slot.
  void _delete(TextEditingController row) {
    if (!mounted) return;
    final index = _keyControllers.indexOf(row);
    if (index == -1) return;
    final key = row.text;
    final value = _valControllers[index].text;
    final enabled = _rowEnabledFlags[index];
    final locked = _locked.remove(row);
    final trailing = index == _keyControllers.length - 1;
    final after = trailing ? null : _keyControllers[index + 1];
    final host = widget.onDeleteRow;
    final canonical = host != null && !_localDraft(row) && !_ambiguous(row);
    final hostIndex = canonical ? _hostIndexFor(index) : -1;
    setState(() {
      _unnamedInHost.remove(row);
      _keyControllers.removeAt(index).dispose();
      _valControllers.removeAt(index).dispose();
      _rowEnabledFlags.removeAt(index);
      if (trailing) _addEmptyRow();
    });
    if (canonical) {
      // Never project the remaining pairs through encode here: an active
      // and a parked parameter may have exactly the same text.
      _lastEmitted = null;
      _pendingRowAction = true;
      host(hostIndex, key);
      return;
    }

    final publish = host == null || key.isNotEmpty;
    if (publish) _emit();
    if (key.isEmpty &&
        value.isEmpty &&
        (trailing || !widget.requireVariableNames)) {
      return;
    }
    final name = key.trim();
    // Do not overwrite a newly created value with this name. In a draft
    // which already has duplicates, allow only the original peers.
    Set<TextEditingController> peers() => {
      if (name.isNotEmpty)
        for (final c in _keyControllers)
          if (c.text.trim() == name) c,
    };
    final siblings = peers();
    var used = false;
    _undoMessenger = ScaffoldMessenger.of(context);
    showAppSnackBar(
      context,
      context.l10n.rowDeleted,
      actionOwner: _undoOwner,
      actionLabel: context.l10n.undo,
      duration: const Duration(seconds: 5),
      onAction: () {
        if (used || !mounted || ModalRoute.of(context)?.isCurrent != true) {
          return;
        }
        used = true;
        if (!setEquals(siblings, peers()) ||
            widget.unavailableNames?.call().containsKey(name) == true) {
          return;
        }
        final next = after == null ? -1 : _keyControllers.indexOf(after);
        final slot = next == -1
            ? index.clamp(0, _keyControllers.length - 1)
            : next;
        final restored = TextEditingController(text: key);
        setState(() {
          if (trailing &&
              _keyControllers.last.text.isEmpty &&
              _valControllers.last.text.isEmpty) {
            _keyControllers.removeLast().dispose();
            _valControllers.removeLast().dispose();
            _rowEnabledFlags.removeLast();
          }
          _keyControllers.insert(slot, restored);
          _valControllers.insert(slot, _newValueController(value));
          _rowEnabledFlags.insert(slot, enabled);
          if (locked) _locked.add(restored);
          if (_keyControllers.last.text.isNotEmpty) _addEmptyRow();
        });
        if (publish) _emit();
      },
    );
  }

  void _toggleSecret(TextEditingController row) {
    final name = row.text.trim();
    if (name.isEmpty || !_keyControllers.contains(row)) return;
    if (_keyControllers.any((c) => c != row && c.text.trim() == name)) return;
    setState(() {
      if (!_locked.remove(row)) _locked.add(row);
    });
    _emit();
  }

  /// Whether host-index translation should use map semantics — explicit via
  /// [KeyValueListEditor.hostIndexing], or inferred from the runtime type of
  /// [KeyValueListEditor.items] under [KeyValueHostIndexing.auto].
  bool get _useMapHostIndexing => switch (widget.hostIndexing) {
    KeyValueHostIndexing.list => false,
    KeyValueHostIndexing.map => true,
    KeyValueHostIndexing.auto => widget.items is Map<Object?, Object?>,
  };

  /// How many canonical (host) rows the first [endExclusive] editor rows
  /// produce, derived through the host's own codec: encode the prefix, count
  /// the decoded result. For an insertion-ordered map host this is exactly
  /// the number of distinct canonical keys in the prefix — first-occurrence
  /// collapse and key canonicalization (env trims) both come from the real
  /// encode, not a re-implementation. Only meaningful when
  /// [_useMapHostIndexing] (map encodes are pure row functions; see
  /// [KeyValueHostIndexing.map]).
  int _canonicalPrefixCount(int endExclusive) {
    final prefix = _rowsForHost(endExclusive);
    return widget.decode(widget.encode(prefix)).length;
  }

  /// Translates an editor row index into the host's decoded-row space by
  /// skipping rows the host's canonical value does not contain. Echo
  /// suppression deliberately keeps such rows alive here (so clearing an
  /// interior key doesn't eat the row mid-edit) — after a clear, raw editor
  /// indices sit one past the host's for everything below it, and
  /// index-based host ops (reorder / duplicate / params' toggle) would hit
  /// the WRONG row. List hosts skip unnamed drafts but count imported
  /// unnamed slots. Map hosts additionally collapse duplicate /
  /// canonically-equal keys, counted via [_canonicalPrefixCount] — see
  /// [KeyValueHostIndexing].
  int _hostIndexFor(int editorIndex) {
    if (_useMapHostIndexing) return _canonicalPrefixCount(editorIndex);
    var count = 0;
    for (var i = 0; i < editorIndex; i++) {
      if (!_localDraft(_keyControllers[i])) count++;
    }
    return count;
  }

  /// Whether the editor row at [editorIndex] has a canonical counterpart the
  /// host can operate on. Lists skip only local drafts. For maps the row
  /// must grow the canonical prefix count, i.e. be stored AND the
  /// first occurrence of its canonical key; a collapsed duplicate (or, for
  /// env, whitespace-only key) row exists only in this editor, exactly like
  /// a local draft, so reorder/duplicate sourced from it must not reach the
  /// host (the index would point at some OTHER row's entry).
  bool _rowCountsInHost(int editorIndex) {
    if (_useMapHostIndexing) {
      return _canonicalPrefixCount(editorIndex + 1) >
          _canonicalPrefixCount(editorIndex);
    }
    return !_localDraft(_keyControllers[editorIndex]);
  }

  // A header's first occurrence supplies its position, the last its value.
  // Neither occurrence alone is a safe target for a map operation. Recheck
  // on activation to cover a sibling renamed before the next frame.
  bool _ambiguous(TextEditingController row) =>
      _useMapHostIndexing &&
      row.text.isNotEmpty &&
      _keyControllers.any((c) => c != row && c.text == row.text);

  void _toggleEnabled(TextEditingController row) {
    final index = _keyControllers.indexOf(row);
    if (index < 0 || index == _keyControllers.length - 1) return;
    // Never park a local draft: read-only hosts would lock it out of editing.
    if (row.text.isEmpty || _ambiguous(row)) return;
    final next = !_rowEnabledFlags[index];
    setState(() => _rowEnabledFlags[index] = next);
    // A restore can cancel this toggle before the next frame. Map-backed
    // headers refresh their mask by key, lists must consult the live rows.
    if (!_useMapHostIndexing) _pendingRowAction = true;
    widget.onToggleEnabled?.call(
      _hostIndexFor(index),
      _keyControllers[index].text,
      _valControllers[index].text,
      next,
    );
  }

  /// Handles a drop from the ReorderableListView. Wired to `onReorderItem`
  /// (not the deprecated `onReorder`), which already reports `newIndex` in
  /// post-removal space — no manual decrement needed. Clamps/excludes around
  /// the trailing auto-blank row defensively, then locally reflects the move
  /// (see [_repositionWithinEnabledRows]) before reporting it to the host —
  /// see the file header's "enabled-subsequence pre-move" gotcha for why this
  /// is scoped to the enabled rows only rather than a flat splice.
  void _handleReorder(int oldIndex, int newIndex) {
    final host = widget.onReorder;
    if (host == null || _variableConflict) return;
    final blankIndex = _keyControllers.length - 1;
    if (oldIndex < 0 || oldIndex >= blankIndex) return;
    if (!_rowEnabledFlags[oldIndex] || _ambiguous(_keyControllers[oldIndex])) {
      return;
    }
    var target = newIndex;
    if (target >= blankIndex) target = blankIndex - 1;
    if (target < 0) target = 0;
    if (target == oldIndex) return;
    // Translate into decoded space BEFORE the local pre-move mutates the
    // controller lists (see _hostIndexFor). hostNew counts over the
    // post-removal sequence — the same space the host applies newIndex in.
    final draggedCountsInHost = _rowCountsInHost(oldIndex);
    final hostOld = _hostIndexFor(oldIndex);
    // `target` indexes the POST-removal editor list; its first `target`
    // entries are original rows [0, target) for a backward drag, and
    // original rows [0, target] minus the dragged row for a forward one.
    // (Map hosts: when the dragged row shares its canonical key with a row
    // it crossed, this prefix arithmetic can undercount by one — such a
    // drag is canonically meaningless anyway and degrades to hostNew ==
    // hostOld, i.e. no host call.)
    final hostNew = oldIndex < target
        ? _hostIndexFor(target + 1) - (draggedCountsInHost ? 1 : 0)
        : _hostIndexFor(target);
    _repositionWithinEnabledRows(oldIndex, target, blankIndex);
    // A dragged row without a canonical counterpart (keyless, or a map
    // host's collapsed duplicate — see _rowCountsInHost), or a drag that
    // only crossed such rows, has nothing for the host to move — the local
    // pre-move above already matches what the host's decoded rows echo.
    if (!draggedCountsInHost || hostNew == hostOld) return;
    // A restore can also cancel a local move. Reconcile with canonical
    // rows even if the incoming model matches the previous frame.
    _pendingRowAction = true;
    host(hostOld, hostNew);
  }

  /// Locally reflects a reorder, but ONLY within the enabled-row
  /// subsequence — disabled (e.g. parked) rows stay pinned at their
  /// absolute slot, exactly mirroring hosts that virtually exclude disabled
  /// rows from the reorder space (params' parked rows ride outside the URL
  /// sequence; see `ParamsTabView.reorder`). When the enabled sequence's
  /// relative order doesn't actually change — a drag that crosses only
  /// disabled rows — nothing moves locally either, so a no-op host
  /// round-trip (or one a caller's own `equals`/`buildWhen` treats as
  /// unchanged) never diverges from canonical order. The trailing auto-blank
  /// row (always "enabled") is deliberately excluded via [blankIndex] so it
  /// can never be pulled into the reshuffle. A disabled row can't itself be
  /// the drag source (its handle is disabled in `build()`), so
  /// `_rowEnabledFlags[oldIndex]` is always true in practice; guarded
  /// defensively anyway.
  void _repositionWithinEnabledRows(int oldIndex, int target, int blankIndex) {
    if (!_rowEnabledFlags[oldIndex]) return;
    final dataFlags = _rowEnabledFlags.sublist(0, blankIndex);
    final oldEnabledIndex = dataFlags.take(oldIndex).where((e) => e).length;
    final flagsAfterRemoval = [...dataFlags]..removeAt(oldIndex);
    final newEnabledIndex = flagsAfterRemoval
        .take(target)
        .where((e) => e)
        .length;
    if (newEnabledIndex == oldEnabledIndex) return;
    setState(() {
      final enabledIndices = [
        for (var i = 0; i < blankIndex; i++)
          if (dataFlags[i]) i,
      ];
      final movedKey = _keyControllers[oldIndex];
      final movedVal = _valControllers[oldIndex];
      final splicedKeys = [for (final i in enabledIndices) _keyControllers[i]]
        ..remove(movedKey);
      final splicedVals = [for (final i in enabledIndices) _valControllers[i]]
        ..remove(movedVal);
      final insertAt = newEnabledIndex.clamp(0, splicedKeys.length);
      splicedKeys.insert(insertAt, movedKey);
      splicedVals.insert(insertAt, movedVal);
      for (final (slot, i) in enabledIndices.indexed) {
        _keyControllers[i] = splicedKeys[slot];
        _valControllers[i] = splicedVals[slot];
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final onDuplicate = widget.onDuplicate;
    final secretNames = widget.secretKeys == null ? null : _lockedNames;
    final conflicts = _conflictingNames;
    final count = _keyControllers.length - 1;
    final projection = _lastEmitted ?? widget.items;
    final repeated =
        _useMapHostIndexing && projection is Map && count > projection.length
        ? _repeatedNames(count)
        : const <String>{};

    Widget row(BuildContext context, int index) {
      final keyController = _keyControllers[index];
      final keyText = keyController.text.trim();
      final isTrailingBlankRow = index == count;
      final named = keyController.text.isNotEmpty;
      final repeatedName = repeated.contains(keyController.text);
      final canAct = !isTrailingBlankRow && named && !repeatedName;

      final showToggles =
          (widget.rowEnabled != null || widget.disabledKeys != null) &&
          widget.onToggleEnabled != null;

      return KeyValueEditorRow(
        key: GlobalObjectKey(keyController),
        insertion: isTrailingBlankRow,
        recentValues: widget.recentValues,
        supportsRecentValues: widget.supportsRecentValues,
        rowIndex: index,
        keyError:
            _variableConflict &&
                conflicts.contains(keyText) &&
                (keyText.isNotEmpty || _requiresName(index))
            ? context.l10n.variableNameConflict
            : null,
        showToggleColumn: showToggles,
        isRowEnabled: _rowEnabledFlags[index],
        onToggleEnabled: showToggles && canAct
            ? () => _toggleEnabled(keyController)
            : null,
        readOnlyWhenDisabled: widget.disabledRowsReadOnly,
        fieldPrefix: widget.fieldPrefix,
        keyController: _keyControllers[index],
        valController: _valControllers[index],

        showSecretToggle: secretNames != null,
        isSecret:
            _locked.contains(keyController) ||
            (secretNames?.contains(keyText) ?? false),
        onToggleSecret:
            secretNames == null ||
                keyText.isEmpty ||
                conflicts.contains(keyText)
            ? null
            : () => _toggleSecret(keyController),
        variableContext: widget.variableContext,
        // Gate on the TRACKED flags (not widget.rowEnabled, whose indices
        // are decoded-space and drift from editor rows after an interior
        // key is cleared — flags follow rows through every local edit).
        showDragHandle: widget.onReorder != null,
        showDuplicate: onDuplicate != null,
        dragEnabled:
            !_variableConflict &&
            !isTrailingBlankRow &&
            !repeatedName &&
            _rowEnabledFlags[index],
        onDuplicate:
            _variableConflict ||
                onDuplicate == null ||
                !canAct ||
                !_rowEnabledFlags[index]
            ? null
            : () {
                // A row without a canonical counterpart (keyless, or a map
                // host's collapsed duplicate — see _rowCountsInHost) has
                // nothing to duplicate; translate the rest into decoded
                // space (_hostIndexFor).
                final current = _keyControllers.indexOf(keyController);
                if (_variableConflict ||
                    current < 0 ||
                    !_rowEnabledFlags[current] ||
                    _ambiguous(keyController) ||
                    !_rowCountsInHost(current)) {
                  return;
                }
                onDuplicate(_hostIndexFor(current));
              },
        onKeyChanged: (val) {
          if (identical(_keyControllers.last, keyController) &&
              (widget.requireVariableNames ? val.trim() : val).isNotEmpty) {
            setState(_addEmptyRow);
          } else if (named != val.isNotEmpty) {
            // The host need not publish a change for an unnamed draft.
            setState(() {});
          }
          _emit();
        },
        onValChanged: (_) => _emit(),
        onDelete: () => _delete(keyController),
      );
    }

    // Native readers expose Flutter's custom Move actions, so the empty
    // row lives outside the reorderable items. On the web, moving an
    // active input between slivers detaches its DOM node and interrupts
    // typing with accessibility enabled. Keep its browser parent stable.
    // _handleReorder rejects any move from or beyond the draft.
    return ReorderableListView.builder(
      shrinkWrap: widget.shrinkWrap,
      scrollController: widget.scrollController,
      buildDefaultDragHandles: false,
      // onReorder is deprecated in this Flutter version (superseded by
      // onReorderItem, which reports newIndex already adjusted for the
      // removed slot) — see _handleReorder's doc comment.
      onReorderItem: _handleReorder,
      itemCount: kIsWeb ? count + 1 : count,
      itemBuilder: row,
      footer: kIsWeb ? null : row(context, count),
    );
  }
}
