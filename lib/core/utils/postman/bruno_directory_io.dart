// Don't follow links or file references from an imported document.
import 'dart:io';

import 'package:getman/core/utils/postman/bruno_directory.dart'
    show PostmanFile, postmanFile;

Map<String, String> readBrunoDirectory(String path) =>
    _readDirectory(path, postman: false);

Map<String, String> readPostmanDirectory(String path) =>
    _readDirectory(path, postman: true);

Map<String, String> _readDirectory(String path, {required bool postman}) {
  if (FileSystemEntity.typeSync(path, followLinks: false) !=
      FileSystemEntityType.directory) {
    throw const FormatException();
  }
  final files = <String, String>{};
  var remaining = 32 * 1024 * 1024;
  var entries = 0;
  void visit(Directory dir, String prefix, int depth) {
    if (depth > 60) throw const FormatException();
    for (final item in dir.listSync(followLinks: false)) {
      if (++entries > 12000) throw const FormatException();
      final part = item.path.split(Platform.pathSeparator).last;
      if ((part.startsWith('.') && !(postman && part == '.resources')) ||
          part == 'node_modules') {
        continue;
      }
      final name = '$prefix$part';
      if (item is Directory) {
        visit(item, '$name/', depth + 1);
      } else if (item is File) {
        if (postman && postmanFile(name) == PostmanFile.unsupported) {
          files[name] = '';
        } else if (name.endsWith('.bru')) {
          files[name] = '';
        } else if (name.endsWith('.yaml') || name.endsWith('.yml')) {
          remaining -= item.lengthSync();
          if (remaining < 0) throw const FormatException();
          files[name] = item.readAsStringSync();
        }
      } else if (postman) {
        // A link is always reported, never opened, even with a request suffix.
        files[name] = '';
      }
    }
  }

  visit(Directory(path), '', 0);
  if (postman) return files;
  if (!files.containsKey('opencollection.yml') &&
      !files.containsKey('opencollection.yaml') &&
      !files.keys.any((f) => f.endsWith('.bru'))) {
    throw const FormatException();
  }
  return files;
}
