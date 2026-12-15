// Resolve OAuth variables at the same boundary as the request URL.
import 'package:getman/core/domain/entities/oauth2_config.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/cancel_handle.dart';
import 'package:getman/core/utils/environment_resolver.dart';
import 'package:getman/core/utils/http_url.dart';
import 'package:getman/features/tabs/domain/repositories/oauth2_repository.dart';

class AcquireOAuth2Token {
  const AcquireOAuth2Token(this.repository);
  final OAuth2Repository repository;
  Future<String> call(
    HttpRequestConfigEntity request,
    Map<String, String> variables, {
    NetworkCancelHandle? cancelHandle,
    String? resolvedUrl,
  }) => repository.tokenFor(
    request.id,
    resolvedUrl ??
        withHttpScheme(EnvironmentResolver.resolve(request.url, variables)),
    OAuth2Config.fromMap(
      EnvironmentResolver.resolveMap(request.auth, variables),
    ),
    cancelHandle: cancelHandle,
  );
}
