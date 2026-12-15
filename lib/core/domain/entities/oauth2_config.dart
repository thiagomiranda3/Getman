// OAuth settings in the existing request auth map. No issued tokens live here.
import 'package:equatable/equatable.dart';

class OAuth2Config extends Equatable {
  const OAuth2Config({
    this.pkce = false,
    this.basic = true,
    this.clientId = '',
    this.clientSecret = '',
    this.tokenUrl = '',
    this.authorizationUrl = '',
    this.redirectUri = defaultCallback,
    this.scope = '',
  });
  factory OAuth2Config.fromMap(Map<String, String> map) => OAuth2Config(
    pkce:
        map['grant_type'] == 'authorization_code_with_pkce' ||
        map['grant_type'] == 'authorization_code',
    basic: map['client_authentication'] != 'body',
    clientId: map['clientId'] ?? '',
    clientSecret: map['clientSecret'] ?? '',
    tokenUrl: map['accessTokenUrl'] ?? '',
    authorizationUrl: map['authUrl'] ?? '',
    redirectUri: map['redirect_uri'] ?? defaultCallback,
    scope: map['scope'] ?? '',
  );
  static const defaultCallback = 'http://127.0.0.1:8765/callback';
  final bool pkce;
  final bool basic;
  final String clientId;
  final String clientSecret;
  final String tokenUrl;
  final String authorizationUrl;
  final String redirectUri;
  final String scope;
  Map<String, String> toMap() => {
    'grant_type': pkce ? 'authorization_code_with_pkce' : 'client_credentials',
    'client_authentication': basic ? 'header' : 'body',
    'clientId': clientId,
    'clientSecret': clientSecret,
    'accessTokenUrl': tokenUrl,
    if (pkce) 'authUrl': authorizationUrl,
    if (pkce) 'redirect_uri': redirectUri,
    'scope': scope,
  };
  OAuth2Config copyWith({
    bool? pkce,
    bool? basic,
    String? clientId,
    String? clientSecret,
    String? tokenUrl,
    String? authorizationUrl,
    String? redirectUri,
    String? scope,
  }) => OAuth2Config(
    pkce: pkce ?? this.pkce,
    basic: basic ?? this.basic,
    clientId: clientId ?? this.clientId,
    clientSecret: clientSecret ?? this.clientSecret,
    tokenUrl: tokenUrl ?? this.tokenUrl,
    authorizationUrl: authorizationUrl ?? this.authorizationUrl,
    redirectUri: redirectUri ?? this.redirectUri,
    scope: scope ?? this.scope,
  );
  @override
  List<Object> get props => [
    pkce,
    basic,
    clientId,
    clientSecret,
    tokenUrl,
    authorizationUrl,
    redirectUri,
    scope,
  ];
}
