// No directory picker on the web.
Map<String, String> readBrunoDirectory(String path) =>
    throw UnsupportedError('Desktop only');

Map<String, String> readPostmanDirectory(String path) =>
    throw UnsupportedError('Desktop only');

enum PostmanFile { request, definition, unsupported }

/// Request assets and scripts are opaque even if they use a YAML extension.
PostmanFile postmanFile(String path) {
  final parts = path.split('/');
  final leaf = parts.removeLast().replaceFirst(RegExp(r'\.yml$'), '.yaml');
  if (leaf == 'definition.yaml' && parts.lastOrNull == '.resources') {
    parts.removeLast();
    if (!parts.any((p) => p.endsWith('.resources'))) {
      return PostmanFile.definition;
    }
  }
  if (leaf.endsWith('.request.yaml') &&
      !parts.any((p) => p.endsWith('.resources'))) {
    return PostmanFile.request;
  }
  return PostmanFile.unsupported;
}
