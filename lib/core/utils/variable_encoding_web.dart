// Local browser encoders for explicit URL and Base64 variable transforms.
// Unpaired UTF-16 surrogates make encodeURIComponent throw. The Dart fallback
// keeps Uri's behavior for that input and works without the browser APIs.
import 'dart:js_interop';

import 'package:getman/core/utils/variable_encoding.dart' as dart;
import 'package:web/web.dart' as web;

@JS('encodeURIComponent')
external String _component(String input);

@JS('btoa')
external String _base64(String binary);

String encodeVariable(String value, {required bool url}) {
  if (!const bool.fromEnvironment('GETMAN_DART_ONLY')) {
    try {
      if (url) return _component(value);
      final bytes = web.TextEncoder().encode(value);
      return _base64(String.fromCharCodes(bytes.toDart));
    } on Object {
      // A missing encoder or rejected string uses the same path as native.
    }
  }
  return dart.encodeVariable(value, url: url);
}
