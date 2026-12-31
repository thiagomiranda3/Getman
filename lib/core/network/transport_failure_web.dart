// Browsers do not distinguish CORS, DNS and TLS failures. Only report the
// offline case when the browser itself knows that the device is offline.
import 'package:getman/core/error/failures.dart';
import 'package:web/web.dart' as web;

NetworkFailureType? transportFailure(
  Object? error, {
  required bool connecting,
}) => connecting && !web.window.navigator.onLine
    ? NetworkFailureType.networkUnavailable
    : null;
