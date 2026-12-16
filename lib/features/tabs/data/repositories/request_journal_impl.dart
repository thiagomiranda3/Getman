// Domain-only messages cross the isolate boundary. Existing request and
// response adapters also encode these records in the portable backup.
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/storage/storage_connection.dart';
import 'package:getman/features/history/data/models/request_config_model.dart';
import 'package:getman/features/tabs/data/models/stored_response_model.dart';
import 'package:getman/features/tabs/domain/repositories/request_journal.dart';
import 'package:hive_ce/hive.dart';

class BackgroundRequestJournal implements RequestJournal {
  const BackgroundRequestJournal(this.connection);
  final StorageConnection connection;
  @override
  Future<List<RequestRevision>> revisions(String id) =>
      connection.invoke(StorageOperation.revisions, id);
  @override
  Future<void> checkpoint(HttpRequestConfigEntity config, {String? name}) =>
      connection.invoke(StorageOperation.checkpoint, (
        requestOnly(config),
        name,
      ));
  @override
  Future<void> clearRevisions(String id) =>
      connection.invoke(StorageOperation.clearRevisions, id);
  @override
  Future<HttpResponseEntity?> baseline(String id) =>
      connection.invoke(StorageOperation.baseline, id);
  @override
  Future<void> setBaseline(String id, HttpResponseEntity? response) =>
      connection.invoke(StorageOperation.setBaseline, (id, response));
}

class HiveRequestJournal implements RequestJournal {
  const HiveRequestJournal(this.box);
  final Box<dynamic> box;
  String _key(String id) => sha256.convert(utf8.encode(id)).toString();
  static RequestRevision _revision(dynamic raw) {
    final row = raw as List;
    return (
      name: row[0] as String?,
      capturedAt: row[1] as int,
      config: (row[2] as HttpRequestConfig).toEntity(),
    );
  }

  static void validate(dynamic value) {
    if (value is StoredResponseModel) {
      if (!canSetBaseline(value.toEntity().response)) {
        throw const FormatException();
      }
      return;
    }
    final rows = value as List;
    if (rows.length > maxRequestRevisions) throw const FormatException();
    rows.forEach(_revision);
  }

  @override
  Future<List<RequestRevision>> revisions(String id) async =>
      ((box.get('v${_key(id)}') as List?) ?? const []).map(_revision).toList();
  @override
  Future<void> checkpoint(
    HttpRequestConfigEntity config, {
    String? name,
  }) async {
    final key = 'v${_key(config.id)}';
    final rows = (box.get(key) as List?) ?? const [];
    final clean = requestOnly(config);
    if (name == null &&
        rows.isNotEmpty &&
        _revision(rows.first).config == clean) {
      return;
    }
    final next = <dynamic>[
      [
        name,
        DateTime.now().millisecondsSinceEpoch,
        HttpRequestConfig.fromEntity(clean),
      ],
      ...rows,
    ];
    if (next.length > maxRequestRevisions) {
      // Evict automatic snapshots before named checkpoints.
      final index = next.lastIndexWhere((row) => (row as List).first == null);
      next.removeAt(index < 0 ? next.length - 1 : index);
    }
    await box.put(key, next);
  }

  @override
  Future<void> clearRevisions(String id) => box.delete('v${_key(id)}');
  @override
  Future<HttpResponseEntity?> baseline(String id) async =>
      (box.get('b${_key(id)}') as StoredResponseModel?)?.toEntity().response;
  @override
  Future<void> setBaseline(String id, HttpResponseEntity? response) async {
    final key = 'b${_key(id)}';
    if (response == null) {
      await box.delete(key);
      return;
    }
    if (!canSetBaseline(response)) throw const FormatException();
    await box.put(
      key,
      StoredResponseModel(
        id: id,
        statusCode: response.statusCode,
        body: response.body,
        headers: response.headers,
        durationMs: response.durationMs,
        timingUs: response.timingUs,
        capturedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }
}
