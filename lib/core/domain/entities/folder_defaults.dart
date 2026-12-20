// Shared HTTP defaults are templates. Empty folder auth continues the walk,
// while explicit noauth stops it. Trust and issued tokens never travel here.
import 'package:equatable/equatable.dart';

class FolderDefaults extends Equatable {
  const new({
    this.auth = const {},
    this.headers = const {},
    this.preRequest = '',
    this.postResponse = '',
  });

  factory fromJson(Object? json) {
    if (json == null) return const FolderDefaults();
    if (json is! Map) throw const FormatException('Invalid folder defaults');
    return FolderDefaults(
      auth: Map<String, String>.from(json['auth'] as Map? ?? const {}),
      headers: Map<String, String>.from(json['headers'] as Map? ?? const {}),
      preRequest: json['preRequest'] as String? ?? '',
      postResponse: json['postResponse'] as String? ?? '',
    );
  }

  final Map<String, String> auth;
  final Map<String, String> headers;
  final String preRequest;
  final String postResponse;

  bool get isEmpty =>
      auth.isEmpty &&
      headers.isEmpty &&
      preRequest.isEmpty &&
      postResponse.isEmpty;

  Map<String, Object> toJson() => {
    if (auth.isNotEmpty) 'auth': auth,
    if (headers.isNotEmpty) 'headers': headers,
    if (preRequest.isNotEmpty) 'preRequest': preRequest,
    if (postResponse.isNotEmpty) 'postResponse': postResponse,
  };

  FolderDefaults copyWith({
    Map<String, String>? auth,
    Map<String, String>? headers,
    String? preRequest,
    String? postResponse,
  }) => FolderDefaults(
    auth: auth ?? this.auth,
    headers: headers ?? this.headers,
    preRequest: preRequest ?? this.preRequest,
    postResponse: postResponse ?? this.postResponse,
  );

  @override
  List<Object> get props => [auth, headers, preRequest, postResponse];
}
