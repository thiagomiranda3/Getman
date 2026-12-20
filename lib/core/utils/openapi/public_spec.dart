// Only accept ordinary public HTTPS hostnames from a README link. No local
// names, numeric hosts, URL credentials, query credentials or custom ports.
export 'package:getman/core/utils/openapi/public_spec_stub.dart'
    if (dart.library.js_interop) 'package:getman/core/utils/openapi/public_spec_web.dart';

bool isPublicSpecUrl(String source) {
  final url = Uri.tryParse(source);
  if (url == null ||
      url.scheme != 'https' ||
      url.userInfo.isNotEmpty ||
      url.port != 443 ||
      url.hasFragment ||
      url.hasQuery ||
      RegExp(r'[\s\\@]').hasMatch(source)) {
    return false;
  }
  final labels = url.host.split('.');
  if (labels.length < 2 ||
      !RegExp(r'^[a-z]{2,63}$').hasMatch(labels.last) ||
      const {
        'local',
        'localhost',
        'lan',
        'internal',
        'home',
        'arpa',
        'invalid',
        'test',
        'onion',
      }.contains(labels.last)) {
    return false;
  }
  return labels.every(
    (s) => RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$').hasMatch(s),
  );
}
