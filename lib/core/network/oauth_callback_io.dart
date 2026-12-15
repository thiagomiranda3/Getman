// Short-lived loopback receiver for the system browser's OAuth redirect.
import 'dart:async';
import 'dart:io';

import 'package:getman/core/network/cancel_handle.dart';
import 'package:url_launcher/url_launcher.dart';

Future<String> requestAuthorizationCode(
  Uri authorization,
  Uri callback,
  NetworkCancelHandle? cancel, {
  Future<bool> Function(Uri)? openBrowser,
}) async {
  final state = authorization.queryParameters['state'];
  if (state == null ||
      state.isEmpty ||
      callback.scheme != 'http' ||
      !const {
        '127.0.0.1',
        '::1',
        'localhost',
      }.contains(callback.host) ||
      !callback.hasPort ||
      callback.port == 0 ||
      callback.userInfo.isNotEmpty ||
      callback.hasQuery ||
      callback.hasFragment ||
      callback.path.isEmpty) {
    throw const FormatException('Invalid loopback callback');
  }
  final server = await HttpServer.bind(
    callback.host == '::1'
        ? InternetAddress.loopbackIPv6
        : InternetAddress.loopbackIPv4,
    callback.port,
  );
  final result = Completer<String>();
  void finish(String code) {
    if (!result.isCompleted) result.complete(code);
  }

  try {
    cancel?.bindCancel((_) => finish(''));
    server.listen((request) async {
      final query = request.uri.queryParameters;
      final valid =
          request.method == 'GET' &&
          request.uri.path == callback.path &&
          request.headers.value(HttpHeaders.hostHeader) == callback.authority &&
          query['state'] == state;
      final code = valid && !query.containsKey('error')
          ? query['code'] ?? ''
          : '';
      final response = request.response;
      response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      response
        ..statusCode = code.isEmpty ? HttpStatus.badRequest : HttpStatus.ok
        ..write(
          code.isEmpty
              ? 'Getman: authorization failed.'
              : 'Getman: authorization received. You can close this window.',
        );
      try {
        await response.close();
      } on IOException {
        /* browser disconnected */
      }
      if (valid) finish(code);
    }, onError: (Object error) => finish(''));
    if (!result.isCompleted) {
      final opened =
          await (openBrowser?.call(authorization) ??
              launchUrl(authorization, mode: LaunchMode.externalApplication));
      if (!opened) finish('');
    }
    return await result.future.timeout(const Duration(minutes: 3));
  } finally {
    await server.close(force: true);
  }
}
