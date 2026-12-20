// Effective HTTP settings captured once at dispatch. Header names compare
// case-insensitively. Only templates are overlaid, never the saved request.
import 'dart:convert';

import 'package:equatable/equatable.dart';
import 'package:getman/core/domain/entities/auth_config.dart';
import 'package:getman/core/domain/entities/folder_defaults.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/domain/entities/request_scripts.dart';

typedef FolderLayer = ({String id, String name, FolderDefaults defaults});
typedef FolderHeader = ({String name, String value, String folder});

class FolderChain extends Equatable {
  const new([this.layers = const []]);
  final List<FolderLayer> layers;

  FolderChain copyWith({List<FolderLayer>? layers}) =>
      FolderChain(layers ?? this.layers);

  FolderLayer? get authSource {
    for (final layer in layers.reversed) {
      final type = layer.defaults.auth['type'];
      if (type != null && type != 'inherit') return layer;
    }
    return null;
  }

  Map<String, FolderHeader> get headers {
    final out = <String, FolderHeader>{};
    for (final layer in layers) {
      for (final entry in layer.defaults.headers.entries) {
        final key = entry.key.toLowerCase();
        if (key.trim() == 'authorization') continue;
        out[key] = (name: entry.key, value: entry.value, folder: layer.name);
      }
    }
    return out;
  }

  HttpRequestConfigEntity apply(HttpRequestConfigEntity request) {
    if (layers.isEmpty) return request;
    final inherited = headers;
    for (final name in [
      ...request.headers.keys,
      ...request.disabledHeaderKeys,
    ]) {
      inherited.remove(name.toLowerCase());
    }
    final parent = request.authConfig.type == AuthType.inherit
        ? authSource
        : null;
    if (parent == null && inherited.isEmpty) return request;
    return request.copyWith(
      auth: parent == null
          ? request.auth
          : AuthConfig.fromMap(parent.defaults.auth).toMap(),
      headers: {
        for (final h in inherited.values) h.name: h.value,
        ...request.headers,
      },
    );
  }

  Iterable<FolderLayer> get hooks => layers.where(
    (f) =>
        f.defaults.preRequest.trim().isNotEmpty ||
        f.defaults.postResponse.trim().isNotEmpty,
  );

  Iterable<FolderLayer> get postHooks =>
      layers.where((f) => f.defaults.postResponse.trim().isNotEmpty);

  Iterable<FolderLayer> get preHooks =>
      layers.where((f) => f.defaults.preRequest.trim().isNotEmpty);

  // Domain-separate chain approvals from standalone scripts. Version zero
  // is never executable and this envelope is only passed to the trust store.
  RequestScripts approval(RequestScripts request) => hooks.isEmpty
      ? request
      : RequestScripts(
          apiVersion: 0,
          preRequest: jsonEncode([
            for (final layer in layers)
              [
                layer.id,
                layer.name,
                layer.defaults.preRequest,
                if (layer.defaults.postResponse.isNotEmpty)
                  layer.defaults.postResponse,
              ],
            [
              request.apiVersion,
              request.preRequest,
              request.preRequestEnabled,
              request.postResponse,
              request.postResponseEnabled,
            ],
          ]),
        );

  @override
  List<Object> get props => [layers];
}
