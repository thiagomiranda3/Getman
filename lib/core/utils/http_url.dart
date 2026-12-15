// Infer a scheme only after variable resolution, preserving templates.
// Never retry with another scheme: even a single POST can have side effects.
String withHttpScheme(String raw) {
  final text = raw.trim();
  if (text.isEmpty ||
      text.startsWith('{{') ||
      RegExp(r'^[a-zA-Z][\w+.-]*://').hasMatch(text)) {
    return text;
  }
  final address = text.startsWith('//') ? text.substring(2) : text;
  final uri = Uri.tryParse('http://$address');
  if (uri == null || uri.host.isEmpty) return text;
  final host = uri.host;
  final local =
      host == 'localhost' ||
      host.endsWith('.localhost') ||
      host.endsWith('.local') ||
      host == '::1' ||
      (host.contains(':') && RegExp('^(f[cd]|fe[89ab])').hasMatch(host)) ||
      _localIpv4(host);
  final http =
      address.split(RegExp('[/#?]')).first.endsWith(':80') ||
      (local && uri.port != 443);
  return http ? 'http://$address' : 'https://$address';
}

bool _localIpv4(String host) {
  final octets = host.split('.').map(int.tryParse).toList();
  if (octets.length != 4 || octets.any((n) => n == null || n < 0 || n > 255)) {
    return false;
  }
  final a = octets[0];
  final b = octets[1]!;
  return a == 10 ||
      a == 127 ||
      (a == 192 && b == 168) ||
      (a == 172 && b >= 16 && b <= 31) ||
      (a == 169 && b == 254);
}
