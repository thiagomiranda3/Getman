// Physical file size, including Hive's append-only overhead.
import 'dart:io';

Future<int?> boxSize(String? path) async {
  if (path == null) return null;
  try {
    return await File(path).length();
  } on FileSystemException {
    return null;
  }
}
