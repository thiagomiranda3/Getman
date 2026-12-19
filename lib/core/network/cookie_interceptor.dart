// Dio interceptor wiring the CookieStore into the live client: attaches the
// jar's Cookie header on each request and captures Set-Cookie on each
// response. No-op on web (kIsWeb) — the browser owns cookies and the XHR
// adapter rejects a manually-set Cookie header anyway.

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:getman/core/network/cookie_store.dart';

/// Dio interceptor that sends jar cookies on requests and captures `Set-Cookie`
/// from responses. No-op on web, where the browser owns cookies and the XHR
/// adapter forbids setting the `Cookie` header anyway.
class CookieInterceptor extends Interceptor {
  new(this.store);
  static const transientKey = 'getman.transient';
  final CookieStore store;

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    if (!kIsWeb) {
      final jar = store.cookieHeaderFor(options.uri);
      if (jar != null && jar.isNotEmpty) {
        final existing = options.headers.entries
            .where((e) => e.key.toLowerCase() == 'cookie')
            .map((e) => e.value?.toString())
            .firstWhere((v) => v != null && v.isNotEmpty, orElse: () => null);
        options.headers['Cookie'] = existing == null ? jar : '$existing; $jar';
      }
    }
    handler.next(options);
  }

  @override
  void onResponse(
    Response<dynamic> response,
    ResponseInterceptorHandler handler,
  ) {
    if (!kIsWeb && response.requestOptions.extra[transientKey] != true) {
      final setCookie = response.headers.map['set-cookie'];
      if (setCookie != null && setCookie.isNotEmpty) {
        store.storeFromSetCookie(
          response.requestOptions.uri,
          setCookie.join(', '),
        );
      }
    }
    handler.next(response);
  }
}
