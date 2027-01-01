// Portable representation of Hive records. Generated adapters emit just
// writeByte/write calls. Keep their stable field IDs and nullable defaults,
// without copying raw Hive files, deleted records or machine-specific paths.
import 'dart:convert';
import 'dart:typed_data';

import 'package:getman/core/storage/hive_boxes.dart';
import 'package:getman/core/storage/vault_boxes.dart';
import 'package:getman/features/collections/data/models/collection_node_model.dart';
import 'package:getman/features/collections/data/models/saved_example_model.dart';
import 'package:getman/features/collections/domain/entities/collection_library.dart';
import 'package:getman/features/cookies/data/models/stored_cookie_model.dart';
import 'package:getman/features/environments/data/models/environment_model.dart';
import 'package:getman/features/history/data/models/request_config_model.dart';
import 'package:getman/features/settings/data/models/settings_model.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/tabs/data/models/multipart_field_model.dart';
import 'package:getman/features/tabs/data/models/panel_model.dart';
import 'package:getman/features/tabs/data/models/parked_param_model.dart';
import 'package:getman/features/tabs/data/models/request_tab_model.dart';
import 'package:getman/features/tabs/data/models/stored_response_model.dart';
import 'package:getman/features/tabs/data/repositories/request_journal_impl.dart';
import 'package:hive_ce/hive.dart';

final _adapters = <Type, TypeAdapter<dynamic>>{
  CollectionNode: CollectionNodeAdapter(),
  SavedExampleModel: SavedExampleModelAdapter(),
  StoredCookieModel: StoredCookieModelAdapter(),
  EnvironmentModel: EnvironmentModelAdapter(),
  HttpRequestConfig: HttpRequestConfigAdapter(),
  HttpRequestTabModel: HttpRequestTabModelAdapter(),
  MultipartFieldModel: MultipartFieldModelAdapter(),
  PanelModel: PanelModelAdapter(),
  ParkedParamModel: ParkedParamModelAdapter(),
  StoredResponseModel: StoredResponseModelAdapter(),
};

Object? _encode(Object? value) {
  if (value == null || value is String || value is num || value is bool) {
    return value;
  }
  if (value is DateTime) return {'date': value.toIso8601String()};
  if (value is List) return value.map(_encode).toList();
  if (value is Map) {
    return {'map': value.map((k, v) => MapEntry(k as String, _encode(v)))};
  }
  final writer = _RecordWriter();
  final adapter = _adapters[value.runtimeType]!..write(writer, value);
  return {'type': adapter.typeId, 'fields': writer.fields};
}

Object? _decode(Object? value) {
  if (value is List) return value.map(_decode).toList();
  if (value is! Map<String, dynamic>) return value;
  if (value['date'] case final String date) return DateTime.parse(date);
  if (value['map'] case final Map<String, dynamic> map) {
    return map.map((k, v) => MapEntry(k, _decode(v)));
  }
  final adapter = _adapters.values.singleWhere(
    (a) => a.typeId == value['type'],
  );
  final reader = _RecordReader(value['fields'] as List);
  final result = adapter.read(reader) as Object;
  if (reader.index != reader.fields.length) throw const FormatException();
  return result;
}

// Unknown adapter operations fail explicitly instead of silently dropping data.
class _RecordWriter implements BinaryWriter {
  final fields = <Object?>[];
  @override
  void writeByte(int byte) => fields.add(byte);
  @override
  void write<T>(T value, {bool withTypeId = true}) =>
      fields.add(_encode(value));
  @override
  Never noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('Unsupported backup writer operation');
}

class _RecordReader implements BinaryReader {
  new(this.fields);
  final List<dynamic> fields;
  int index = 0;
  @override
  int readByte() => fields[index++] as int;
  @override
  dynamic read([int? typeId]) => _decode(fields[index++]);
  @override
  Never noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('Unsupported backup reader operation');
}

/// The worker validates every box before the first mutation. All writes are
/// idempotent, so an interrupted boot can retry the pending restore.
class BackupCodec {
  static const collectionKey = 'collection_library_v1';
  static String encodeLibrary(CollectionLibrary data) => jsonEncode({
    'tags': data.tags.map((id, tags) => MapEntry(id, tags.toList())),
    'smart': data.smart,
    if (data.workspacePaused) 'workspacePaused': true,
    if (data.sourceOrder.isNotEmpty) 'sourceOrder': data.sourceOrder,
    if (data.operations.isNotEmpty) 'operations': data.operations,
    'trash': [
      for (final t in data.trash.values)
        {
          'node': _encode(CollectionNode.fromEntity(t.node)),
          'ancestors': t.ancestors,
          'index': t.index,
          'deletedAt': t.deletedAt,
        },
    ],
  });
  static CollectionLibrary decodeLibrary(String? raw) {
    if (raw == null) return const CollectionLibrary();
    final data = jsonDecode(raw) as Map<String, dynamic>;
    final trash = <String, TrashedNode>{};
    for (final row in (data['trash'] as List).cast<Map<String, dynamic>>()) {
      final node = (_decode(row['node'])! as CollectionNode).toEntity();
      trash[node.id] = (
        receipt: Object(),
        node: node,
        ancestors: List<String>.from(row['ancestors'] as List),
        index: row['index'] as int,
        deletedAt: row['deletedAt'] as int,
      );
    }
    return CollectionLibrary(
      tags: (data['tags'] as Map<String, dynamic>).map(
        (k, v) => MapEntry(k, Set<String>.from(v as List)),
      ),
      smart: Map<String, String>.from(data['smart'] as Map),
      workspacePaused: data['workspacePaused'] == true,
      sourceOrder: Map<String, int>.from(
        data['sourceOrder'] as Map? ?? const {},
      ),
      operations: Map<String, String>.from(
        data['operations'] as Map? ?? const {},
      ),
      trash: trash,
    );
  }

  static SettingsEntity _portable(SettingsEntity settings) => settings.copyWith(
    workspacePath: null,
    workspaceBookmark: null,
    clientCertificates: const [],
    clientCertPath: null,
    clientKeyPath: null,
    clientCertPassphrase: null,
  );

  static Uint8List snapshot(List<Box<dynamic>> boxes, SettingsEntity settings) {
    return utf8.encode(
      jsonEncode({
        'settings': SettingsModel.fromEntity(_portable(settings)).toJson(),
        for (final box in boxes)
          if (box.name != HiveBoxes.scriptTrust)
            logicalName(box.name): [
              for (final key in box.keys) [key, _encode(box.get(key))],
            ],
      }),
    );
  }

  static Future<SettingsEntity> read(
    Uint8List bytes, {
    required bool apply,
  }) async {
    final json = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    final settings = _portable(
      SettingsModel.fromJson(json['settings'] as Map<String, dynamic>)
          .toEntity(),
    );
    final writes = <Future<void> Function()>[];
    void prepare<T>(String name, void Function(T) validate) {
      final rows = json[name] as List;
      final values = <dynamic, T>{};
      for (final row in rows.cast<List<dynamic>>()) {
        final key = row.first as Object;
        if (row.length != 2 ||
            (key is! String && key is! int) ||
            values.containsKey(key)) {
          throw const FormatException();
        }
        final value = _decode(row.last) as T;
        if (name == HiveBoxes.tabsMeta && key == collectionKey) {
          decodeLibrary(value as String);
        }
        validate(value);
        values[key] = value;
      }
      writes.add(() async {
        final box = localBox<T>(name);
        await box.putAll(values);
        await box.deleteAll(
          box.keys.where((k) => !values.containsKey(k)).toList(),
        );
        await box.flush();
      });
    }

    // Backups created before the journal existed restore an empty journal.
    json.putIfAbsent(HiveBoxes.requestJournal, () => <dynamic>[]);
    prepare<dynamic>(HiveBoxes.requestJournal, HiveRequestJournal.validate);
    prepare<CollectionNode>(HiveBoxes.collections, (m) => m.toEntity());
    prepare<EnvironmentModel>(HiveBoxes.environments, (m) => m.toEntity());
    prepare<HttpRequestConfig>(HiveBoxes.history, (m) => m.toEntity());
    prepare<HttpRequestTabModel>(HiveBoxes.tabs, (m) => m.toEntity());
    prepare<PanelModel>(HiveBoxes.panels, (m) => m.toEntity({}));
    prepare<dynamic>(HiveBoxes.tabsMeta, (v) {
      if (v is! String && (v is! List || !v.every((e) => e is String))) {
        throw const FormatException();
      }
    });
    prepare<StoredCookieModel>(HiveBoxes.cookies, (m) => m.toCookie());
    prepare<int>(HiveBoxes.bodyFieldDictionary, (_) {});
    if (apply) {
      await Hive.box<String>(HiveBoxes.scriptTrust).clear();
      for (final write in writes) {
        await write();
      }
    }
    return settings;
  }
}
