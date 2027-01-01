// Render curl snippets from the resolved request.
part of 'package:getman/core/utils/code_gen_service.dart';

String _curl(_Effective e) {
  final b = StringBuffer('curl --request ${e.method} \\\n')
    ..write("  --url '${_shellSq(e.url)}'");
  e.headers.forEach((k, v) {
    b.write(" \\\n  --header '${_shellSq(k)}: ${_shellSq(v)}'");
  });
  switch (e.bodyType) {
    case BodyType.none:
      break;
    case BodyType.raw:
    case BodyType.graphql:
      if (e.rawBody.isNotEmpty) {
        // A leading @ in an editor is text, never an instruction to read
        // a file. Keep the binary branch's explicit reference separate.
        final flag = e.rawBody.startsWith('@') ? '--data-raw' : '--data';
        b.write(" \\\n  $flag '${_shellSq(e.rawBody)}'");
      }
    case BodyType.urlencoded:
      b.write(" \\\n  --data '${_shellSq(_urlEncodedString(e.formFields))}'");
    case BodyType.multipart:
      for (final f in e.formFields) {
        if (f.isFile) {
          final path = f.filePath;
          if (path == null || path.isEmpty) continue;
          final spec = '${f.name}=@${_curlFormPath(path)}';
          b.write(" \\\n  --form '${_shellSq(spec)}'");
        } else {
          // --form-string, not --form: curl reinterprets a leading @/< as
          // a file reference and a `;type=`/`;filename=` suffix as a hint
          // in --form values, while the real send path posts the literal
          // text — the exported snippet must match the wire.
          b.write(" \\\n  --form-string '${_shellSq('${f.name}=${f.value}')}'");
        }
      }
    case BodyType.binary:
      final path = e.binaryPath;
      if (path != null && path.isNotEmpty) {
        b.write(" \\\n  --data-binary '@${_shellSq(path)}'");
      }
  }
  return b.toString();
}

// Multipart has its own quoting inside the shell argument. A comma would
// separate files and a semicolon would start per-field metadata.
String _curlFormPath(String path) {
  if (!path.contains(RegExp('[,;"]')) && path.trim() == path) return path;
  final escaped = path.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
  return '"$escaped"';
}
