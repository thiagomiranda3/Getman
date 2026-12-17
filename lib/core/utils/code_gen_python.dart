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
      b.write('data = ${_pyObject(e.formFields)}\n');
      extra.add('data=data');
    case BodyType.multipart:
      b.write(
        '# Content-Type (with the multipart boundary) is set by requests.\n'
        'files = {\n',
      );
      for (final f in e.formFields) {
        if (f.name.isEmpty) continue;
        if (f.isFile) {
          b.write(
            "    '${_sq(f.name)}': open('${_sq(f.filePath ?? '')}', "
            "'rb'),\n",
          );
        } else {
          b.write("    '${_sq(f.name)}': (None, '${_sq(f.value)}'),\n");
        }
      }
      b.write('}\n');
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
