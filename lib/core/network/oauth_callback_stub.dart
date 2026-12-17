// Web has no native loopback listener.
import 'package:getman/core/network/cancel_handle.dart';

Future<String> requestAuthorizationCode(
  Uri authorization,
  Uri callback,
  NetworkCancelHandle? cancel,
) async => throw const FormatException('OAuth PKCE requires the desktop app.');
