// A local mTLS identity matches one exact TLS destination. Its PEM files
// remain outside Getman and the record is omitted from portable backups.
import 'package:equatable/equatable.dart';

class ClientCertificate extends Equatable {
  const new({
    required this.authority,
    required this.certificate,
    required this.privateKey,
    this.passphrase,
  });

  final String authority;
  final String certificate;
  final String privateKey;
  final String? passphrase;

  static String? normalize(String input) {
    final raw = input.trim();
    if (raw.isEmpty ||
        raw.endsWith(':') ||
        RegExp(r'[^a-zA-Z0-9.\[\]:_-]').hasMatch(raw)) {
      return null;
    }
    final uri = Uri.tryParse('https://$raw');
    if (uri == null || uri.host.isEmpty || uri.port < 1 || uri.port > 65535) {
      return null;
    }
    return _authority(uri);
  }

  static String _authority(Uri uri) {
    final host = uri.host.contains(':') ? '[${uri.host}]' : uri.host;
    return '$host:${uri.hasPort ? uri.port : 443}';
  }

  bool matches(Uri uri) =>
      (uri.scheme == 'https' || uri.scheme == 'wss') &&
      _authority(uri) == authority;

  ClientCertificate copyWith({
    String? authority,
    String? certificate,
    String? privateKey,
    String? passphrase,
  }) => ClientCertificate(
    authority: authority ?? this.authority,
    certificate: certificate ?? this.certificate,
    privateKey: privateKey ?? this.privateKey,
    passphrase: passphrase ?? this.passphrase,
  );

  @override
  bool get stringify => false;

  @override
  List<Object?> get props => [authority, certificate, privateKey, passphrase];
}
