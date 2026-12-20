// Local environment credentials. Only the HTTP send path receives their values.
// A destination is an exact HTTPS origin, never a suffix match or a URL prefix.
import 'package:equatable/equatable.dart';

class RestrictedSecret extends Equatable {
  new({required this.value, required Iterable<String> destinations})
    : destinations = Set.unmodifiable(destinations.map(parseDestination)) {
    if (this.destinations.isEmpty || value.isEmpty || value.contains('{{')) {
      throw const FormatException('Invalid restricted secret');
    }
  }

  final String value;
  final Set<String> destinations;

  static String parseDestination(String input) {
    final uri = Uri.tryParse(input.trim());
    if (!RegExp(
          r'^https://[^/?#\\\s]+/?$',
          caseSensitive: false,
        ).hasMatch(input.trim()) ||
        uri == null ||
        !validTarget(uri) ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        uri.hasQuery ||
        uri.hasFragment ||
        input.contains(r'\') ||
        input.contains('@') ||
        input.contains('%') ||
        input.contains('*')) {
      throw const FormatException('Expected an exact HTTPS origin');
    }
    return uri.origin;
  }

  static bool validTarget(Uri uri) =>
      uri.scheme == 'https' &&
      uri.host.isNotEmpty &&
      !uri.host.contains('%') &&
      uri.userInfo.isEmpty &&
      uri.port > 0 &&
      uri.port <= 65535;

  RestrictedSecret copyWith({String? value, Iterable<String>? destinations}) =>
      RestrictedSecret(
        value: value ?? this.value,
        destinations: destinations ?? this.destinations,
      );

  @override
  List<Object?> get props => [value, destinations];

  @override
  String toString() => 'RestrictedSecret(***)';
}
