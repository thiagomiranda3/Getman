// Per-send transport and origin-aware redirect policy.
part of 'package:getman/core/network/network_service.dart';

class _RedirectChain {
  _RedirectChain(
    this.url,
    this.method,
    this.data,
    this.query,
    Map<String, dynamic>? headers,
  ) : headers = {...?headers};
  String url;
  String method;
  dynamic data;
  Map<String, dynamic>? query;
  final Map<String, dynamic> headers;

  static const Set<int> _redirectStatuses = {301, 302, 303, 307, 308};

  Future<Response<ResponseBody>> send(Dio client, CancelToken cancelToken) {
    final currentData = data;
    // Dio finalizes a FormData on send, and a finalized instance throws if
    // reused — so a body-preserving redirect (307/308, or 301/302 on a
    // non-POST) would fail on hop 2 with an opaque StateError. Send a
    // clone each hop and keep the original pristine (FormData.clone() is
    // dio's documented retry mechanism). String/Map/List bodies re-send
    // safely as-is.
    final hopData = currentData is FormData ? currentData.clone() : currentData;
    return client.request<ResponseBody>(
      url,
      data: hopData,
      queryParameters: query,
      options: Options(
        method: method,
        headers: headers,
        responseType: ResponseType.stream,
        followRedirects: false,
      ),
      cancelToken: cancelToken,
    );
  }

  Future<bool> follow(
    Response<ResponseBody> response,
    int count,
    int maxRedirects,
  ) async {
    final status = response.statusCode ?? 0;
    final location = response.headers.value('location')?.trim();
    final ref = (location == null || location.isEmpty)
        ? null
        : Uri.tryParse(location);

    if (ref == null || !_redirectStatuses.contains(status)) return false;
    if (count >= maxRedirects) {
      // Surface the same class of error Dio would when the HttpClient
      // exceeds its redirect limit (mapped to NetworkFailure.unknown).
      throw DioException(
        requestOptions: response.requestOptions,
        message: 'Redirect limit ($maxRedirects) exceeded',
      );
    }
    // Free the 3xx body's socket before the next hop.
    await _drain(response.data?.stream);

    final fromUri = response.requestOptions.uri;
    final nextUri = fromUri.resolveUri(ref);

    // Method/body transform (browser/curl convention): 303 always becomes
    // a bodyless GET; 301/302 do too when the method was POST; 307/308
    // (and non-POST 301/302) keep both.
    final wasPost = method.toUpperCase() == 'POST';
    final toGet =
        status == 303 || ((status == 301 || status == 302) && wasPost);
    if (toGet) {
      method = 'GET';
      data = null;
      headers.removeWhere((k, _) {
        final lk = k.toLowerCase();
        return lk == 'content-type' || lk == 'content-length';
      });
    }
    // Never leak credentials across an origin boundary: strip the
    // dart:io nonRedirectHeaders set, including authorization AND the
    // cookie headers — a hand-typed `Cookie: session=…` row must not
    // follow a redirect to a different origin any more than a bearer
    // token does. (Jar cookies are safe either way: the interceptor
    // re-matches them per hop.)
    // Uri.port resolves omitted default ports (HTTP 80 / HTTPS 443).
    if (nextUri.scheme != fromUri.scheme ||
        nextUri.host.toLowerCase() != fromUri.host.toLowerCase() ||
        nextUri.port != fromUri.port) {
      const nonRedirectHeaders = {
        'authorization',
        'www-authenticate',
        'cookie',
        'cookie2',
      };
      headers.removeWhere(
        (k, _) => nonRedirectHeaders.contains(k.toLowerCase()),
      );
    }

    url = nextUri.toString();
    query = null;

    return true;
  }

  /// Consumes and discards a redirect response's body stream so its underlying
  /// connection is released before the next hop. Best-effort — a stream error
  /// here must not fail the send.
  Future<void> _drain(Stream<Uint8List>? stream) async {
    if (stream == null) return;
    try {
      await stream.drain<void>();
    } on Object catch (_) {
      // Ignore: the redirect's body is irrelevant, and any error will resurface
      // on the next hop's request if the connection is truly broken.
    }
  }
}
