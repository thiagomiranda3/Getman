// The reference encoding for explicit variable transforms and browser fallback.
import 'dart:convert';

String encodeVariable(String value, {required bool url}) =>
    url ? Uri.encodeComponent(value) : base64Encode(utf8.encode(value));
