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
import 'package:uuid/uuid.dart';

class BackgroundRequestJournal implements RequestJournal {
  const new(this.connection);
  final StorageConnection connection;
  @override
  Future<List<RequestRevision>> revisions(String id) =>
      connection.invoke(StorageOperation.revisions, id);
  @override
  Future<RevisionSnapshot> revisionSnapshot(String id) =>
      connection.invoke(StorageOperation.revisions, (withReceiptFor: id));
  @override
  Future<void> checkpoint(HttpRequestConfigEntity config, {String? name}) =>
      connection.invoke(StorageOperation.checkpoint, (
        requestOnly(config),
        name,
      ));
  @override
  Future<bool> clearRevisions(RevisionReceipt expected) =>
      connection.invoke(StorageOperation.clearRevisions, expected);
  @override
  Future<HttpResponseEntity?> baseline(String id) =>
      connection.invoke(StorageOperation.baseline, id);
  @override
  Future<void> setBaseline(String id, HttpResponseEntity? response) =>
      connection.invoke(StorageOperation.setBaseline, (id, response));
}

class HiveRequestJournal implements RequestJournal {
  new(this.box);
  final Box<dynamic> box;

  // An eager Hive box returns the stored list itself. Every checkpoint
  // and restore replaces that list. Weak keys release old snapshots and a
  // new owner cannot accept a receipt from before a close or restart.
  final _tokens = Expando<String>();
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

  List<dynamic> _rows(String id) =>
      (box.get('v${_key(id)}') as List?) ?? const [];

  @override
  Future<List<RequestRevision>> revisions(String id) async =>
      _rows(id).map(_revision).toList();

  @override
  Future<RevisionSnapshot> revisionSnapshot(String id) async {
    final rows = _rows(id);
    final token = _tokens[rows] ??= const Uuid().v4();
    return (
      receipt: (configId: id, token: token),
      items: rows.map(_revision).toList(),
    );
  }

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
  Future<bool> clearRevisions(RevisionReceipt expected) async {
    // Check and delete in the same FIFO command, without yielding between.
    final key = 'v${_key(expected.configId)}';
    final rows = box.get(key) as List?;
    if (rows == null || _tokens[rows] != expected.token) return false;
    await box.delete(key);
    return true;
  }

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
