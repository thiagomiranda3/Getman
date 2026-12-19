// Don't follow links or file references from an imported document.
import 'dart:io';

Map<String, String> readBrunoDirectory(String path) {
  final files = <String, String>{};
  var remaining = 32 * 1024 * 1024;
  var entries = 0;
  void visit(Directory dir, String prefix, int depth) {
    if (depth > 60) throw const FormatException();
    for (final item in dir.listSync(followLinks: false)) {
      if (++entries > 12000) throw const FormatException();
      final part = item.path.split(Platform.pathSeparator).last;
      if (part.startsWith('.') || part == 'node_modules') continue;
      final name = '$prefix$part';
      if (item is Directory) {
        visit(item, '$name/', depth + 1);
      } else if (item is File) {
        if (name.endsWith('.bru')) {
          files[name] = '';
        } else if (name.endsWith('.yaml') || name.endsWith('.yml')) {
          remaining -= item.lengthSync();
          if (remaining < 0) throw const FormatException();
          files[name] = item.readAsStringSync();
        }
      }
    }
  }

  visit(Directory(path), '', 0);
  if (!files.containsKey('opencollection.yml') &&
      !files.containsKey('opencollection.yaml') &&
      !files.keys.any((f) => f.endsWith('.bru'))) {
    throw const FormatException();
  }
  return files;
}
