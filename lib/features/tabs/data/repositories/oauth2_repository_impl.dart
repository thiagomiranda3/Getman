// OAuth 2.0 token exchange, refresh and in-memory cache. A dedicated transport
// keeps provider credentials out of the user's cookies, redirects and history.
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:getman/core/domain/entities/oauth2_config.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/network/network_config.dart';
import 'package:getman/core/network/network_service.dart';
import 'package:getman/core/network/oauth_callback.dart';
import 'package:getman/features/tabs/domain/repositories/oauth2_repository.dart';

typedef _Token = ({String access, String? refresh, DateTime? expiry});
typedef _Key = ({String id, String origin, OAuth2Config config});

class OAuth2RepositoryImpl implements OAuth2Repository {
  new({
    NetworkService? network,
    DateTime Function()? now,
    Future<String> Function(Uri, Uri, NetworkCancelHandle?)? authorize,
  }) : _network =
           network ??
           NetworkService(
             dio: NetworkService.buildDio(
               const NetworkConfig(followRedirects: false),
             ),
             maxResponseBytes: 1024 * 1024,
           ),
       _now = now ?? DateTime.now,
       _authorize = authorize ?? requestAuthorizationCode;
  final NetworkService _network;
  final DateTime Function() _now;
  final Future<String> Function(Uri, Uri, NetworkCancelHandle?) _authorize;
  final _tokens = <_Key, _Token>{};
  final _pending = <_Key, Future<_Token>>{};

  @override
  void clear(String requestId) {
    _tokens.removeWhere((k, _) => k.id == requestId);
    _pending.removeWhere((k, _) => k.id == requestId);
  }

  @override
  Future<String> tokenFor(
    String requestId,
    String url,
    OAuth2Config config, {
    NetworkCancelHandle? cancelHandle,
  }) async {
    final target = Uri.tryParse(url);
    if (target == null ||
        !const {'https', 'http'}.contains(target.scheme) ||
        target.host.isEmpty ||
        config.clientId.trim().isEmpty ||
        !_safeEndpoint(config.tokenUrl) ||
        (config.pkce && !_safeEndpoint(config.authorizationUrl)) ||
        config.toMap().values.any((s) => s.contains('{{'))) {
      throw const NetworkFailure(
        'OAuth 2.0: check the client ID, HTTPS endpoints and variables.',
        type: NetworkFailureType.badResponse,
      );
    }
    if (cancelHandle?.transientInput ?? false) {
      return (await _exchange(config, null, cancelHandle)).access;
    }
    final key = (id: requestId, origin: target.origin, config: config);
    final previous = _tokens[key];
    if (previous != null && (previous.expiry?.isAfter(_now()) ?? true)) {
      return previous.access;
    }
    final pending = _pending.putIfAbsent(
      key,
      () => _exchange(config, previous?.refresh, cancelHandle),
    );
    try {
      final token = await pending;
      if (identical(_pending[key], pending)) {
        _tokens.remove(key);
        if (_tokens.length >= 64) _tokens.remove(_tokens.keys.first);
        _tokens[key] = token;
      }
      return token.access;
    } on Exception {
      if (cancelHandle?.isCancelled ?? false) {
        throw const NetworkFailure(
          'Cancelled',
          type: NetworkFailureType.cancelled,
        );
      }
      // Do not expose the provider's response, URL or credentials in history.
      throw const NetworkFailure(
        'OAuth 2.0: check client credentials, callback and scope.',
        type: NetworkFailureType.badResponse,
      );
    } finally {
      if (identical(_pending[key], pending)) {
        _pending.removeWhere((k, _) => k == key);
      }
    }
  }

  static bool _safeEndpoint(String text) {
    final uri = Uri.tryParse(text);
    return uri != null &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty &&
        !uri.hasFragment &&
        (uri.scheme == 'https' ||
            (uri.scheme == 'http' &&
                const {'localhost', '127.0.0.1', '::1'}.contains(uri.host)));
  }

  static String _random() {
    final random = Random.secure();
    return base64Url
        .encode(List.generate(32, (_) => random.nextInt(256)))
        .replaceAll('=', '');
  }

  Future<Map<String, String>> _authorization(
    OAuth2Config config,
    NetworkCancelHandle? cancel,
  ) async {
    final verifier = _random();
    final challenge = base64Url
        .encode(sha256.convert(ascii.encode(verifier)).bytes)
        .replaceAll('=', '');
    final uri = Uri.parse(config.authorizationUrl);
    final code = await _authorize(
      uri.replace(
        queryParameters: {
          ...uri.queryParameters,
          'response_type': 'code',
          'client_id': config.clientId,
          'redirect_uri': config.redirectUri,
          'state': _random(),
          'code_challenge_method': 'S256',
          'code_challenge': challenge,
          if (config.scope.isNotEmpty) 'scope': config.scope,
        },
      ),
      Uri.parse(config.redirectUri),
      cancel,
    );
    if (code.isEmpty || (cancel?.isCancelled ?? false)) {
      throw const FormatException();
    }
    return {
      'grant_type': 'authorization_code',
      'redirect_uri': config.redirectUri,
      'code': code,
      'code_verifier': verifier,
    };
  }

  Future<_Token> _exchange(
    OAuth2Config config,
    String? refresh,
    NetworkCancelHandle? cancel,
  ) async {
    final basic = config.basic && config.clientSecret.isNotEmpty;
    final fields = <String, String>{
      if (refresh != null) ...{
        'grant_type': 'refresh_token',
        'refresh_token': refresh,
      } else if (config.pkce)
        ...await _authorization(config, cancel)
      else ...{
        'grant_type': 'client_credentials',
        if (config.scope.isNotEmpty) 'scope': config.scope,
      },
      if (!basic) ...{
        'client_id': config.clientId,
        if (config.clientSecret.isNotEmpty)
          'client_secret': config.clientSecret,
      },
    };
    final credentials = [
      config.clientId,
      config.clientSecret,
    ].map(Uri.encodeQueryComponent).join(':');
    final authorization = base64.encode(utf8.encode(credentials));
    final response = await _network.request(
      method: 'POST',
      url: config.tokenUrl,
      cancelHandle: cancel,
      headers: {
        'Content-Type': 'application/x-www-form-urlencoded',
        'Accept': 'application/json',
        if (basic) 'Authorization': 'Basic $authorization',
      },
      data: Uri(queryParameters: fields).query,
    );
    if (response.statusCode != 200) {
      if (refresh != null &&
          response.statusCode == 400 &&
          _invalidGrant(response.body)) {
        return await _exchange(config, null, cancel);
      }
      throw const FormatException();
    }
    final json = jsonDecode(response.body);
    if (json is! Map<String, dynamic>) throw const FormatException();
    final access = json['access_token'];
    final type = json['token_type'];
    final rotated = json['refresh_token'];
    final seconds = int.tryParse(json['expires_in'].toString());
    if (access is! String ||
        access.isEmpty ||
        RegExp(r'\s').hasMatch(access) ||
        (type != null && type.toString().toLowerCase() != 'bearer') ||
        (json.containsKey('expires_in') &&
            (seconds == null || seconds < 0 || seconds > 315360000))) {
      throw const FormatException();
    }
    return (
      access: access,
      refresh: rotated is String && rotated.isNotEmpty ? rotated : refresh,
      expiry: seconds == null
          ? null
          : _now().add(Duration(seconds: seconds - min(30, seconds ~/ 10))),
    );
  }

  static bool _invalidGrant(String body) {
    final json = jsonDecode(body);
    return json is Map<String, dynamic> && json['error'] == 'invalid_grant';
  }
}
