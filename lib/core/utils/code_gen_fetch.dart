// Render fetch snippets from the resolved request.
part of 'package:getman/core/utils/code_gen_service.dart';

String _fetch(_Effective e) {
  final b = StringBuffer();
  final opts = StringBuffer()..write("  method: '${e.method}',\n");
  final headers = e.headersForFormEncoder();
  if (headers.isNotEmpty) {
    opts.write('  headers: {\n');
    _writeHeaders(opts, headers, '    ', javaScript: true);
    opts.write('  },\n');
  }
  switch (e.bodyType) {
    case BodyType.none:
      break;
    case BodyType.raw:
    case BodyType.graphql:
      if (e.rawBody.isNotEmpty) {
        opts.write('  body: ${_jsString(e.rawBody)},\n');
      }
    case BodyType.urlencoded:
      opts.write(
        '  body: new URLSearchParams(${_jsSearchParams(e.formFields)}),\n',
      );
    case BodyType.multipart:
      b.write(
        '// Content-Type (with the multipart boundary) is set by fetch.\n'
        'const form = new FormData();\n',
      );
      for (final f in e.formFields) {
        if (f.isFile) {
          final path = _singleLine(f.filePath ?? '').replaceAll('*/', r'*\/');
          b.write("// form.append('${_sq(f.name)}', /* File for $path */);\n");
        } else {
          b.write("form.append('${_sq(f.name)}', '${_sq(f.value)}');\n");
        }
      }
      opts.write('  body: form,\n');
    case BodyType.binary:
      b.write(
        '// Attach the file at ${_singleLine(e.binaryPath ?? '')} as the request body.\n',
      );
  }
  b
    ..write("fetch('${_sq(e.url)}', {\n")
    ..write(opts.toString())
    ..write('});');
  return b.toString();
}
