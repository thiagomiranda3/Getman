// Session tokens scoped to request, destination and resolved settings.
import 'package:getman/core/domain/entities/oauth2_config.dart';
import 'package:getman/core/network/cancel_handle.dart';

abstract interface class OAuth2Repository {
  Future<String> tokenFor(
    String requestId,
    String url,
    OAuth2Config config, {
    NetworkCancelHandle? cancelHandle,
  });
  void clear(String requestId);
}
