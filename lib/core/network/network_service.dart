// NetworkService: builds/owns the live Dio client and performs every HTTP
// send, streaming the response body so it can be capped at
// kMaxRenderableResponseBytes, classified (textual vs media/binary), and
// decoded honoring a declared charset — oversize bodies become a "too
// large" placeholder instead of buffering into memory. Bodyless responses
// (HEAD, 1xx/204/304) skip the declared-Content-Length too-large early-out:
// their Content-Length legally echoes the representation size with zero
// body bytes. Response Content-Encoding is handled case-insensitively:
// gzip/deflate bodies the platform didn't decompress are decoded via the
// content_encoding.dart seam (dart:io-free here); br/zstd/unknown become an
// "unsupported" placeholder instead of mojibake.
//
// Gotchas: redirects are followed with a MANUAL loop, not Dio's built-in
// follow — each hop is sent with followRedirects:false so the cookie
// interceptor runs per hop (a login 302's Set-Cookie is captured and
// re-matched on the next hop; dart:io's auto-follow would discard it). 303
// and POST-triggered 301/302 become bodyless GETs; 307/308 (and non-POST
// 301/302) keep method+body; `Authorization` is stripped whenever a
// redirect changes scheme, host, or effective port. applyConfig rebuilds the
// HTTP adapter only when NetworkConfig.sameAdapterConfig says a field changed
// (SSL/proxy/cert), closing the replaced adapter — timeout/redirect-count
// edits just mutate BaseOptions in place.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:getman/core/domain/entities/restricted_secret.dart';
import 'package:getman/core/domain/persistence_limits.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/network/cancel_handle.dart';
import 'package:getman/core/network/content_encoding.dart';
import 'package:getman/core/network/cookie_interceptor.dart';
import 'package:getman/core/network/default_user_agent.dart';
import 'package:getman/core/network/dio_adapter_config.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/network/network_config.dart';
import 'package:getman/core/network/request_inspection.dart';
import 'package:getman/core/processing/engine.dart';
import 'package:getman/core/utils/byte_format.dart';
import 'package:getman/core/utils/header_utils.dart';
import 'package:getman/core/utils/response_media.dart';

// Re-exported so existing data-layer / test importers of `network_service.dart`
// keep resolving `NetworkCancelHandle` without churn; the domain layer imports
// `cancel_handle.dart` directly to stay dio/flutter-free.
export 'package:getman/core/network/cancel_handle.dart';

part 'package:getman/core/network/inspect_hop.dart';
part 'package:getman/core/network/redirect_chain.dart';
part 'package:getman/core/network/response_reader.dart';

class NetworkService {
  new({
    required this._dio,
    this._maxResponseBytes = kMaxRenderableResponseBytes,
    this._contentDecoder = decodeContentEncoding,
  });
  final Dio _dio;
  final int _maxResponseBytes;
  final ContentEncodingDecoder _contentDecoder;

  /// The adapter-relevant config of the last [applyConfig] that rebuilt the
  /// adapter. Null until the first swap so an initial [applyConfig] always
  /// configures the adapter.
  NetworkConfig? _adapterConfig;

  static final _verifyTls = Expando<bool>();

  static Dio buildDio([
    NetworkConfig config = NetworkConfig.defaults,
    Interceptor? cookieInterceptor,
  ]) {
    // responseType: stream delivers the body as a raw byte stream so we can
    // cap it at _maxResponseBytes, classify it, and either decode to a String
    // (textual) or keep the raw bytes (media/binary) without two JSON passes.
    final dio = Dio(
      BaseOptions(
        connectTimeout: Duration(milliseconds: config.connectTimeoutMs),
        sendTimeout: Duration(milliseconds: config.sendTimeoutMs),
        receiveTimeout: Duration(milliseconds: config.receiveTimeoutMs),
        followRedirects: config.followRedirects,
        maxRedirects: config.maxRedirects,
        validateStatus: (_) => true,
        listFormat: ListFormat.multi,
        responseType: ResponseType.stream,
      ),
    );
    _verifyTls[dio] = config.verifySsl;
    configureHttpAdapter(
      dio,
      verifySsl: config.verifySsl,
      proxyUrl: config.proxyUrl,
      clientCertificates: config.clientCertificates,
    );
    if (cookieInterceptor != null) dio.interceptors.add(cookieInterceptor);
    // No dio LogInterceptor: it dumps a verbose *** Request *** / *** Response ***
    // block to the console on every send (and its onResponse prints regardless
    // of the `request` flag). The app already records every request in History
    // and surfaces responses + typed NetworkFailures in its own UI.
    return dio;
  }

  /// Re-applies [config] to the live client without rebuilding it: timeouts and
  /// follow/max-redirects are mutated on [BaseOptions]; SSL/proxy/client-cert
  /// swap the adapter. Interceptors (e.g. the cookie jar) are preserved.
  void applyConfig(NetworkConfig config) {
    _dio.options
      ..connectTimeout = Duration(milliseconds: config.connectTimeoutMs)
      ..sendTimeout = Duration(milliseconds: config.sendTimeoutMs)
      ..receiveTimeout = Duration(milliseconds: config.receiveTimeoutMs)
      ..followRedirects = config.followRedirects
      ..maxRedirects = config.maxRedirects;
    // Rebuilding the adapter drops its socket pool, so only swap when an
    // adapter-relevant field actually changed — not on every timeout/redirect
    // keystroke (which used to orphan a fresh IOHttpClientAdapter each time).
    if (_adapterConfig != null && _adapterConfig!.sameAdapterConfig(config)) {
      return;
    }
    _adapterConfig = config;
    _verifyTls[_dio] = config.verifySsl;
    final old = _dio.httpClientAdapter;
    configureHttpAdapter(
      _dio,
      verifySsl: config.verifySsl,
      proxyUrl: config.proxyUrl,
      clientCertificates: config.clientCertificates,
    );
    // Release the replaced adapter's connections. The web stub leaves the
    // adapter untouched (no-op), so only close when it was actually swapped.
    if (!identical(_dio.httpClientAdapter, old)) old.close();
  }

  Future<HttpResponseEntity> request({
    required String url,
    required String method,
    Map<String, dynamic>? queryParameters,
    dynamic data,
    Map<String, dynamic>? headers,
    NetworkCancelHandle? cancelHandle,
  }) async {
    final stopwatch = Stopwatch()..start();
    final cancelToken = CancelToken();
    cancelHandle?.bindCancel(cancelToken.cancel);

    // Redirects are followed manually (followRedirects: false per hop) so each
    // hop is a full Dio request: the cookie interceptor runs per hop, capturing
    // a login 302's Set-Cookie and sending it on the next hop — dart:io's auto
    // follow discards intermediate 3xx headers and reuses the original Cookie.
    final followRedirects = _dio.options.followRedirects;
    final maxRedirects = _dio.options.maxRedirects;

    final chain = _RedirectChain(url, method, data, queryParameters, headers);
    var redirects = 0;
    final timingUs = <int>[];

    try {
      while (true) {
        final response = await chain.send(
          _dio,
          cancelToken,
          transient: cancelHandle?.transientInput ?? false,
          allowedOrigins: cancelHandle?.secretDestinations,
        );
        final status = response.statusCode ?? 0;
        final trace = cancelHandle?.inspection;
        if (trace != null) _inspect(trace, response.requestOptions, status);

        if (followRedirects &&
            await chain.follow(response, redirects, maxRedirects)) {
          timingUs.add(stopwatch.elapsedMicroseconds);
          redirects++;
          continue;
        }

        timingUs.add(stopwatch.elapsedMicroseconds);

        return await _ResponseReader(
          _maxResponseBytes,
          _contentDecoder,
          response,
          chain.url,
          stopwatch,
          timingUs,
          cancelToken,
        ).read(chain.method);
      }
    } on NetworkFailure {
      stopwatch.stop();
      rethrow;
    } on DioException catch (e) {
      stopwatch.stop();
      final trace = cancelHandle?.inspection;
      if (trace != null &&
          trace.hops.length == redirects &&
          !CancelToken.isCancel(e)) {
        _inspect(trace, e.requestOptions, e.response?.statusCode ?? 0);
      }
      throw mapDioException(e);
    } catch (e) {
      stopwatch.stop();
      throw NetworkFailure(e.toString(), type: NetworkFailureType.unknown);
    }
  }

  @visibleForTesting
  NetworkFailure mapDioException(DioException e) {
    switch (e.type) {
      case DioExceptionType.cancel:
        return const NetworkFailure(
          'Request cancelled',
          type: NetworkFailureType.cancelled,
        );
      case DioExceptionType.connectionTimeout:
        return NetworkFailure(
          e.message ?? 'Connection timed out',
          type: NetworkFailureType.connectionTimeout,
        );
      case DioExceptionType.connectionError:
        return NetworkFailure(
          e.message ?? 'Connection failed',
          type: NetworkFailureType.connectionError,
        );
      case DioExceptionType.sendTimeout:
        return NetworkFailure(
          e.message ?? 'Send timeout',
          type: NetworkFailureType.sendTimeout,
        );
      case DioExceptionType.transformTimeout:
      case DioExceptionType.receiveTimeout:
        return NetworkFailure(
          e.message ?? 'Receive timeout',
          type: NetworkFailureType.receiveTimeout,
        );
      case DioExceptionType.badCertificate:
        return NetworkFailure(
          e.message ?? 'Bad certificate',
          type: NetworkFailureType.badCertificate,
        );
      case DioExceptionType.badResponse:
        return NetworkFailure(
          e.message ?? 'Bad response',
          type: NetworkFailureType.badResponse,
          statusCode: e.response?.statusCode,
        );
      case DioExceptionType.unknown:
        return NetworkFailure(
          e.message ?? e.toString(),
          type: NetworkFailureType.unknown,
        );
    }
  }
}
