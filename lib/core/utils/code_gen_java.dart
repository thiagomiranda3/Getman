// Render java snippets from the resolved request.
part of 'package:getman/core/utils/code_gen_service.dart';

String _javaOkHttp(_Effective e) {
  final b = StringBuffer('OkHttpClient client = new OkHttpClient();\n\n');
  var bodyExpr = 'null';

  switch (e.bodyType) {
    case BodyType.none:
      break;
    case BodyType.raw:
    case BodyType.graphql:
      if (e.rawBody.isNotEmpty) {
        final ct = _contentTypeOf(e.headers, 'application/json');
        final rawLiteral = _dqString(e.rawBody);
        b
          ..write(
            'MediaType mediaType = MediaType.parse(${_dqString(ct)});\n',
          )
          ..write(
            'RequestBody body = '
            'RequestBody.create($rawLiteral, mediaType);\n\n',
          );
        bodyExpr = 'body';
      }
    case BodyType.urlencoded:
      b.write('RequestBody body = new FormBody.Builder()\n');
      for (final f in e.formFields) {
        if (f.isFile || f.name.isEmpty) continue;
        b.write('  .add(${_dqString(f.name)}, ${_dqString(f.value)})\n');
      }
      b.write('  .build();\n\n');
      bodyExpr = 'body';
    case BodyType.multipart:
      b.write(
        'RequestBody body = '
        'new MultipartBody.Builder().setType(MultipartBody.FORM)\n',
      );
      for (final f in e.formFields) {
        if (f.name.isEmpty) continue;
        if (f.isFile) {
          b.write(
            '  // .addFormDataPart(${_dqString(f.name)}, "${f.filePath ?? ''}", '
            'RequestBody.create(new File("${f.filePath ?? ''}"), null))\n',
          );
        } else {
          b.write(
            '  .addFormDataPart('
            '${_dqString(f.name)}, ${_dqString(f.value)})\n',
          );
        }
      }
      b.write('  .build();\n\n');
      bodyExpr = 'body';
    case BodyType.binary:
      b.write(
        '// Read the file at ${e.binaryPath ?? ''} into a RequestBody '
        '(RequestBody.create(new File(...), mediaType)).\n',
      );
      b.write('RequestBody body = null;\n\n');
      bodyExpr = 'body';
  }

  // The body/mediaType carries the content-type for any non-empty body, so
  // skip a redundant (and for multipart, boundary-less) Content-Type header.
  final skipContentType = e.bodyType != BodyType.none;

  b
    ..write('Request request = new Request.Builder()\n')
    ..write('  .url(${_dqString(e.url)})\n')
    ..write('  .method("${e.method}", $bodyExpr)\n');
  e.headers.forEach((k, v) {
    if (skipContentType && k.toLowerCase() == 'content-type') return;
    b.write('  .addHeader(${_dqString(k)}, ${_dqString(v)})\n');
  });
  b
    ..write('  .build();\n\n')
    ..write('Response response = client.newCall(request).execute();\n')
    ..write('System.out.println(response.body().string());');
  return b.toString();
}
