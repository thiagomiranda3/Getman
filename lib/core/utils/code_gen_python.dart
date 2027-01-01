// Render python snippets from the resolved request.
part of 'package:getman/core/utils/code_gen_service.dart';

String _python(_Effective e) {
  final b = StringBuffer('import requests\n\n')
    ..write("url = '${_sq(e.url)}'\n")
    ..write('headers = {\n');
  _writeHeaders(b, e.headersForFormEncoder(), '    ');
  b.write('}\n');

  final extra = <String>['headers=headers'];
  switch (e.bodyType) {
    case BodyType.none:
      break;
    case BodyType.raw:
    case BodyType.graphql:
      if (e.rawBody.isNotEmpty) {
        b.write('data = ${_pyString(e.rawBody)}\n');
        extra.add('data=data');
      }
    case BodyType.urlencoded:
      _writePythonForm(b, e);
      extra.add('data=data');
    case BodyType.multipart:
      b.write(
        '# Content-Type (with the multipart boundary) is set by requests.\n',
      );
      _writePythonForm(b, e);
      extra.add('files=files');
    case BodyType.binary:
      b.write("data = open('${_sq(e.binaryPath ?? '')}', 'rb')\n");
      extra.add('data=data');
  }

  b
    ..write(
      '\nresponse = '
      "requests.request('${e.method}', url, ${extra.join(', ')})\n",
    )
    ..write('print(response.text)');
  return b.toString();
}

/// requests accepts ordered pairs for both data and files. Keep text parts
/// in files as (None, value) so they can share names and order with uploads.
void _writePythonForm(StringBuffer b, _Effective e) {
  final multipart = e.bodyType == BodyType.multipart;
  final pairs = _needsFormPairs(e.formFields);
  b
    ..write(multipart ? 'files = ' : 'data = ')
    ..write(pairs ? '[' : '{');
  if (multipart) b.writeln();
  var first = true;
  for (final f in e.formFields) {
    final key = "'${_sq(f.name)}'";
    final value = switch (e.bodyType) {
      BodyType.multipart when f.isFile =>
        "open('${_sq(f.filePath ?? '')}', 'rb')",
      BodyType.multipart => "(None, '${_sq(f.value)}')",
      _ => "'${_sq(f.value)}'",
    };
    if (multipart) {
      b.write('    ');
    } else if (!first) {
      b.write(', ');
    }
    b.write(pairs ? '($key, $value)' : '$key: $value');
    if (multipart) b.writeln(',');
    first = false;
  }
  b.writeln(pairs ? ']' : '}');
}
