// Pure field-level 3-way merge for git-rebase conflicts: reconciles a
// request/folder node's base/incoming/yours versions field-by-field,
// returning a best-effort merged node plus the FieldConflicts that need a
// user decision, for ConflictService/ConflictBloc to surface.
import 'package:collection/collection.dart';
import 'package:equatable/equatable.dart';
import 'package:getman/core/domain/entities/body_type.dart';
import 'package:getman/core/domain/entities/folder_defaults.dart';
import 'package:getman/core/domain/entities/multipart_field_entity.dart';
import 'package:getman/core/domain/entities/parked_param_entity.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/domain/entities/request_scripts.dart';
import 'package:getman/core/network/request_kind.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';

/// What kind of value a [FieldConflict] carries. `scalar`/`mapEntry` show the
/// raw incoming/yours strings; `opaque`/`list` are whole-field (auth,
/// formFields) where the raw values aren't surfaced.
enum FieldConflictKind { scalar, mapEntry, opaque, list }

/// Sentinel carried in a `FileResolution.fieldChoices` value for a
/// [FieldConflictKind.mapEntry] field when the chosen side DELETED the key
/// (its value is null). Distinguishes "remove this header/variable" from an
/// empty-string value — collapsing null to `''` would resurrect the key
/// empty in the resolved file. Contains a NUL so no real edited value can
/// collide with it.
const String kFieldDeletedMarker = '\u0000<deleted>';

/// One field of a request/folder node that [ThreeWayMerge] could not
/// auto-resolve because both `incoming` and `yours` changed it differently
/// from `base`. Field labels mirror the vocabulary used by
/// `lib/features/collections/domain/logic/semantic_diff.dart` (e.g. "url",
/// "header 'X'", "authentication", "variable 'Y'", "child order") so the
/// resolver UI and the diff viewer read the same names.
class FieldConflict extends Equatable {
  const new({
    required this.field,
    required this.kind,
    this.incoming,
    this.yours,
  });

  final String field;
  final FieldConflictKind kind;

  /// Null for opaque/list conflicts (auth, formFields) where the raw value
  /// isn't shown.
  final String? incoming;
  final String? yours;

  @override
  List<Object?> get props => [field, kind, incoming, yours];
}

/// Result of a field-level 3-way merge: a best-effort [merged] node with
/// every auto-resolvable field applied (unresolved fields left at the
/// `incoming` value) plus the [conflicts] that still need a user decision.
/// An empty [conflicts] list means the node fully auto-merged.
class NodeMergeResult {
  const new({required this.merged, required this.conflicts});

  final CollectionNodeEntity merged;
  final List<FieldConflict> conflicts;
}

const _mapEq = MapEquality<String, String>();
const _formFieldsEq = ListEquality<MultipartFieldEntity>();
const _secretKeysEq = SetEquality<String>();
const _parkedParamsEq = ListEquality<ParkedParamEntity>();

/// Pure field-level 3-way merge for collection nodes, driven by a rebase
/// conflict's base (stage 1) / incoming (stage 2, upstream) / yours (stage 3,
/// your replayed commit) versions. No IO, no Flutter — pure Dart +
/// equatable + collection only (`domain_no_infrastructure_imports`).
class ThreeWayMerge {
  const new _();

  // A tag has binary membership. Both sides changing it implies agreement.
  static Set<String> _mergeTags(
    CollectionNodeEntity? base,
    CollectionNodeEntity? incoming,
    CollectionNodeEntity? yours,
  ) {
    final old = base?.sharedTags ?? const <String>{};
    final remote = incoming?.sharedTags ?? const <String>{};
    final local = yours?.sharedTags ?? const <String>{};
    return {
      ...remote.intersection(local),
      ...remote.difference(old),
      ...local.difference(old),
    };
  }

  /// Merges a request leaf. [base]/[incoming]/[yours] may each be null (e.g.
  /// [base] is null for an add/add conflict).
  static NodeMergeResult mergeRequest(
    CollectionNodeEntity? base,
    CollectionNodeEntity? incoming,
    CollectionNodeEntity? yours,
  ) {
    final skeleton = incoming ?? yours ?? base;
    if (skeleton == null) {
      throw ArgumentError(
        'mergeRequest requires at least one of base/incoming/yours',
      );
    }
    final conflicts = <FieldConflict>[];

    final name = _pick(
      conflicts,
      'name',
      base?.name,
      incoming?.name,
      yours?.name,
      _displayString,
    );
    final isFavorite = _pick(
      conflicts,
      'favorite',
      base?.isFavorite,
      incoming?.isFavorite,
      yours?.isFavorite,
      (v) => '${v ?? false}',
    );
    final description = _pick(
      conflicts,
      'description',
      base?.description,
      incoming?.description,
      yours?.description,
      _displayString,
    );
    final mergedConfig = _mergeConfig(
      conflicts,
      base?.config,
      incoming?.config,
      yours?.config,
    );

    final merged = skeleton.copyWith(
      name: name,
      isFavorite: isFavorite,
      // copyWith's `??` cannot clear a field, so a picked deletion (null) is
      // normalized to '' — the serializer omits empty descriptions, making
      // null and '' the same "no description" on the wire.
      description: description ?? '',
      sharedTags: _mergeTags(base, incoming, yours),
      config: mergedConfig,
    );
    return NodeMergeResult(merged: merged, conflicts: conflicts);
  }

  /// Merges a folder node's own fields (name, favorite, variables,
  /// secretKeys) and reports a "child order" conflict when the persisted
  /// [baseOrder]/[incomingOrder]/[yoursOrder] child-name lists diverge on all
  /// three sides. Does not reconcile the actual `children` list — that's a
  /// structural concern handled above this pure engine.
  static NodeMergeResult mergeFolder(
    CollectionNodeEntity? base,
    List<String> baseOrder,
    CollectionNodeEntity? incoming,
    List<String> incomingOrder,
    CollectionNodeEntity? yours,
    List<String> yoursOrder,
  ) {
    final skeleton = incoming ?? yours ?? base;
    if (skeleton == null) {
      throw ArgumentError(
        'mergeFolder requires at least one of base/incoming/yours',
      );
    }
    final conflicts = <FieldConflict>[];

    final name = _pick(
      conflicts,
      'name',
      base?.name,
      incoming?.name,
      yours?.name,
      _displayString,
    );
    final isFavorite = _pick(
      conflicts,
      'favorite',
      base?.isFavorite,
      incoming?.isFavorite,
      yours?.isFavorite,
      (v) => '${v ?? false}',
    );
    final description = _pick(
      conflicts,
      'description',
      base?.description,
      incoming?.description,
      yours?.description,
      _displayString,
    );
    final original = base?.folderDefaults ?? const FolderDefaults();
    final remote = incoming?.folderDefaults ?? const FolderDefaults();
    final local = yours?.folderDefaults ?? const FolderDefaults();
    if (local != remote && local != original && remote != original) {
      conflicts.add(
        const FieldConflict(
          field: 'folder defaults',
          kind: FieldConflictKind.opaque,
        ),
      );
    }
    final variables = _mergeMap(
      conflicts,
      'variable',
      base?.variables ?? const {},
      incoming?.variables ?? const {},
      yours?.variables ?? const {},
    );
    final secretKeys = _mergeSecretKeys(
      conflicts,
      base?.secretKeys ?? const {},
      incoming?.secretKeys ?? const {},
      yours?.secretKeys ?? const {},
    );

    // childOrder is a scalar over the joined string — reported only, not
    // reconstructed into `children` (structural, handled elsewhere).
    _pick(
      conflicts,
      'child order',
      baseOrder.join(', '),
      incomingOrder.join(', '),
      yoursOrder.join(', '),
      (v) => v,
    );

    final merged = skeleton.copyWith(
      name: name,
      isFavorite: isFavorite,
      // See mergeRequest: '' (not null) so a picked deletion actually clears.
      description: description ?? '',
      sharedTags: _mergeTags(base, incoming, yours),
      folderDefaults: remote == original ? local : remote,
      variables: variables,
      secretKeys: secretKeys,
    );
    return NodeMergeResult(merged: merged, conflicts: conflicts);
  }

  static RequestScripts _mergeScripts(
    List<FieldConflict> conflicts,
    RequestScripts base,
    RequestScripts incoming,
    RequestScripts yours,
  ) => RequestScripts(
    apiVersion: _pick(
      conflicts,
      'scripts.apiVersion',
      base.apiVersion,
      incoming.apiVersion,
      yours.apiVersion,
      (v) => '$v',
    ),
    preRequest: _pick(
      conflicts,
      'scripts.preRequest',
      base.preRequest,
      incoming.preRequest,
      yours.preRequest,
      (v) => v,
    ),
    postResponse: _pick(
      conflicts,
      'scripts.postResponse',
      base.postResponse,
      incoming.postResponse,
      yours.postResponse,
      (v) => v,
    ),
    preRequestEnabled: _pick(
      conflicts,
      'scripts.preRequestEnabled',
      base.preRequestEnabled,
      incoming.preRequestEnabled,
      yours.preRequestEnabled,
      (v) => '$v',
    ),
    postResponseEnabled: _pick(
      conflicts,
      'scripts.postResponseEnabled',
      base.postResponseEnabled,
      incoming.postResponseEnabled,
      yours.postResponseEnabled,
      (v) => '$v',
    ),
  );

  static String _displayString(String? value) => value ?? '';

  static HttpRequestConfigEntity? _mergeConfig(
    List<FieldConflict> conflicts,
    HttpRequestConfigEntity? base,
    HttpRequestConfigEntity? incoming,
    HttpRequestConfigEntity? yours,
  ) {
    final skeleton = incoming ?? yours ?? base;
    if (skeleton == null) return null;

    String? pickText(
      String field,
      String? Function(HttpRequestConfigEntity) read,
    ) => _pick(
      conflicts,
      field,
      base == null ? null : read(base),
      incoming == null ? null : read(incoming),
      yours == null ? null : read(yours),
      _displayString,
    );

    final method = pickText('method', (config) => config.method);
    final url = pickText('url', (config) => config.url);
    // `kind` is persisted as the enum's NAME (the serializer's git-friendly
    // wire form, omitted when http), so it merges as a scalar over that name
    // — the same shape as bodyType over its wire string.
    final kindName = pickText('kind', (config) => config.kind.name);
    final bodyTypeWire = pickText(
      'body type',
      (config) => config.bodyType.wire,
    );
    final body = pickText('body', (config) => config.body);
    final graphqlVariables = pickText(
      'GraphQL variables',
      (config) => config.graphqlVariables,
    );
    final bodyFilePath = pickText(
      'binary file',
      (config) => config.bodyFilePath,
    );
    final headers = _mergeMap(
      conflicts,
      'header',
      base?.headers ?? const {},
      incoming?.headers ?? const {},
      yours?.headers ?? const {},
    );
    final auth = _mergeAuth(
      conflicts,
      base?.auth ?? const {},
      incoming?.auth ?? const {},
      yours?.auth ?? const {},
    );
    final formFields = _mergeFormFields(
      conflicts,
      base?.formFields ?? const [],
      incoming?.formFields ?? const [],
      yours?.formFields ?? const [],
    );
    final disabledParams = _mergeDisabledParams(
      conflicts,
      base?.disabledParams ?? const [],
      incoming?.disabledParams ?? const [],
      yours?.disabledParams ?? const [],
    );
    final disabledHeaderKeys = _mergeDisabledHeaderKeys(
      conflicts,
      base?.disabledHeaderKeys ?? const {},
      incoming?.disabledHeaderKeys ?? const {},
      yours?.disabledHeaderKeys ?? const {},
    );

    return skeleton.copyWith(
      scripts: _mergeScripts(
        conflicts,
        base?.scripts ?? const RequestScripts(),
        incoming?.scripts ?? const RequestScripts(),
        yours?.scripts ?? const RequestScripts(),
      ),
      method: method,
      url: url,
      headers: headers,
      body: body,
      auth: auth,
      bodyType: BodyType.fromWire(bodyTypeWire),
      // Lenient, like the serializer: unknown/blank names read as http (the
      // same default as an absent `kind` key on disk).
      kind:
          RequestKind.values.firstWhereOrNull((k) => k.name == kindName) ??
          RequestKind.http,
      formFields: formFields,
      bodyFilePath: bodyFilePath,
      graphqlVariables: graphqlVariables,
      disabledParams: disabledParams,
      disabledHeaderKeys: disabledHeaderKeys,
    );
  }

  /// Core per-field rule: `incoming == yours` -> agree; `incoming == base` ->
  /// auto-merge `yours`; `yours == base` -> auto-merge `incoming`; else -> a
  /// true conflict (value left at `incoming`, both candidates recorded).
  static T _pick<T>(
    List<FieldConflict> conflicts,
    String field,
    T base,
    T incoming,
    T yours,
    String Function(T value) show, {
    FieldConflictKind kind = FieldConflictKind.scalar,
  }) {
    if (incoming == yours) return incoming;
    if (incoming == base) return yours;
    if (yours == base) return incoming;
    conflicts.add(
      FieldConflict(
        field: field,
        kind: kind,
        incoming: show(incoming),
        yours: show(yours),
      ),
    );
    return incoming;
  }

  /// Maps (headers, folder variables) are merged per key over the union of
  /// keys from all three sides, applying [_pick]'s rule to each key.
  static Map<String, String> _mergeMap(
    List<FieldConflict> conflicts,
    String label,
    Map<String, String> base,
    Map<String, String> incoming,
    Map<String, String> yours,
  ) {
    final result = <String, String>{};
    for (final key in {...base.keys, ...incoming.keys, ...yours.keys}) {
      final b = base[key];
      final i = incoming[key];
      final y = yours[key];
      String? resolved;
      if (i == y) {
        resolved = i;
      } else if (i == b) {
        resolved = y;
      } else if (y == b) {
        resolved = i;
      } else {
        conflicts.add(
          FieldConflict(
            field: "$label '$key'",
            kind: FieldConflictKind.mapEntry,
            incoming: i,
            yours: y,
          ),
        );
        resolved = i;
      }
      if (resolved != null) result[key] = resolved;
    }
    return result;
  }

  static Set<String> _mergeSecretKeys(
    List<FieldConflict> conflicts,
    Set<String> base,
    Set<String> incoming,
    Set<String> yours,
  ) {
    if (_secretKeysEq.equals(incoming, yours)) return incoming;
    if (_secretKeysEq.equals(incoming, base)) return yours;
    if (_secretKeysEq.equals(yours, base)) return incoming;
    conflicts.add(
      const FieldConflict(field: 'secret keys', kind: FieldConflictKind.list),
    );
    return incoming;
  }

  static Map<String, String> _mergeAuth(
    List<FieldConflict> conflicts,
    Map<String, String> base,
    Map<String, String> incoming,
    Map<String, String> yours,
  ) {
    if (_mapEq.equals(incoming, yours)) return incoming;
    if (_mapEq.equals(incoming, base)) return yours;
    if (_mapEq.equals(yours, base)) return incoming;
    conflicts.add(
      const FieldConflict(
        field: 'authentication',
        kind: FieldConflictKind.opaque,
      ),
    );
    return incoming;
  }

  static List<MultipartFieldEntity> _mergeFormFields(
    List<FieldConflict> conflicts,
    List<MultipartFieldEntity> base,
    List<MultipartFieldEntity> incoming,
    List<MultipartFieldEntity> yours,
  ) {
    if (_formFieldsEq.equals(incoming, yours)) return incoming;
    if (_formFieldsEq.equals(incoming, base)) return yours;
    if (_formFieldsEq.equals(yours, base)) return incoming;
    conflicts.add(
      const FieldConflict(field: 'form fields', kind: FieldConflictKind.list),
    );
    return incoming;
  }

  /// Whole-field 3-way merge for the B1 parked-params list, same shape as
  /// [_mergeFormFields] (list of structured rows, no raw values surfaced on
  /// conflict). FIX C1: previously unhandled, so a locally-parked param
  /// silently reverted to `incoming ?? yours ?? base` whenever ANY other
  /// config field also conflicted — deleting the park with no conflict
  /// raised.
  static List<ParkedParamEntity> _mergeDisabledParams(
    List<FieldConflict> conflicts,
    List<ParkedParamEntity> base,
    List<ParkedParamEntity> incoming,
    List<ParkedParamEntity> yours,
  ) {
    if (_parkedParamsEq.equals(incoming, yours)) return incoming;
    if (_parkedParamsEq.equals(incoming, base)) return yours;
    if (_parkedParamsEq.equals(yours, base)) return incoming;
    conflicts.add(
      const FieldConflict(
        field: 'disabled params',
        kind: FieldConflictKind.list,
      ),
    );
    return incoming;
  }

  /// Whole-field 3-way merge for the B1 disabled-header-keys set, same shape
  /// as [_mergeSecretKeys] (its closest existing sibling by type). FIX C1:
  /// previously unhandled — see [_mergeDisabledParams].
  static Set<String> _mergeDisabledHeaderKeys(
    List<FieldConflict> conflicts,
    Set<String> base,
    Set<String> incoming,
    Set<String> yours,
  ) {
    if (_secretKeysEq.equals(incoming, yours)) return incoming;
    if (_secretKeysEq.equals(incoming, base)) return yours;
    if (_secretKeysEq.equals(yours, base)) return incoming;
    conflicts.add(
      const FieldConflict(
        field: 'disabled headers',
        kind: FieldConflictKind.list,
      ),
    );
    return incoming;
  }
}
