// Translate authentication in both directions.
part of 'package:getman/core/utils/postman/postman_collection_mapper.dart';

/// Maps the request's auth to a Postman `auth` block. `none` and `inherit`
/// emit nothing — in Postman, no auth block means "inherit from parent",
/// which is the closest match for both.
Map<String, dynamic>? _authToPostman(AuthConfig auth) {
  switch (auth.type) {
    case AuthType.none:
    case AuthType.inherit:
      return null;
    case AuthType.oauth2:
      return {
        'type': 'oauth2',
        'oauth2': [
          for (final e in auth.oauth2.toMap().entries)
            if (e.key != 'clientSecret' ||
                RegExp(r'^\{\{[^{}]+\}\}$').hasMatch(e.value))
              {'key': e.key, 'value': e.value, 'type': 'string'},
        ],
      };
    case AuthType.bearer:
      return {
        'type': 'bearer',
        'bearer': [
          {'key': 'token', 'value': auth.token, 'type': 'string'},
        ],
      };
    case AuthType.basic:
      return {
        'type': 'basic',
        'basic': [
          {'key': 'username', 'value': auth.username, 'type': 'string'},
          {'key': 'password', 'value': auth.password, 'type': 'string'},
        ],
      };
    case AuthType.apiKey:
      return {
        'type': 'apikey',
        'apikey': [
          {'key': 'key', 'value': auth.apiKeyName, 'type': 'string'},
          {'key': 'value', 'value': auth.apiKeyValue, 'type': 'string'},
          {'key': 'in', 'value': auth.apiKeyLocation.wire, 'type': 'string'},
        ],
      };
  }
}

/// Inverse of [_authToPostman]. Unknown/absent types (incl. Postman's
/// `noauth`) map to the empty map (= [AuthType.none]).
Map<String, String> _parseAuth(dynamic auth) {
  if (auth is! Map) return const {};
  String param(String section, String key) {
    final list = auth[section];
    if (list is! List) return '';
    for (final entry in list.whereType<Map<dynamic, dynamic>>()) {
      if (entry['key'] == key) {
        final value = entry['value'];
        return value is String ? value : (value?.toString() ?? '');
      }
    }
    return '';
  }

  switch (auth['type']) {
    case 'oauth2':
      final grant = param('oauth2', 'grant_type');
      if (!const {
        'authorization_code',
        'authorization_code_with_pkce',
        'client_credentials',
      }.contains(grant)) {
        return const {};
      }
      return AuthConfig.fromMap({
        'type': 'oauth2',
        for (final key in const [
          'grant_type',
          'client_authentication',
          'clientId',
          'clientSecret',
          'accessTokenUrl',
          'authUrl',
          'redirect_uri',
          'scope',
        ])
          if (param('oauth2', key).isNotEmpty) key: param('oauth2', key),
      }).toMap();
    case 'bearer':
      return AuthConfig(
        type: AuthType.bearer,
        token: param('bearer', 'token'),
      ).toMap();
    case 'basic':
      return AuthConfig(
        type: AuthType.basic,
        username: param('basic', 'username'),
        password: param('basic', 'password'),
      ).toMap();
    case 'apikey':
      return AuthConfig(
        type: AuthType.apiKey,
        apiKeyName: param('apikey', 'key'),
        apiKeyValue: param('apikey', 'value'),
        apiKeyLocation: ApiKeyLocation.fromWire(param('apikey', 'in')),
      ).toMap();
    default:
      return const {};
  }
}
