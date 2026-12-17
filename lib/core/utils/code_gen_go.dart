// Render go snippets from the resolved request.
part of 'package:getman/core/utils/code_gen_service.dart';

String _goNetHttp(_Effective e) {
  final imports = <String>{'fmt', 'io', 'net/http'};
  final body = StringBuffer();
  final comments = StringBuffer();
  var reqBodyArg = 'nil';

  switch (e.bodyType) {
    case BodyType.none:
      break;
    case BodyType.raw:
    case BodyType.graphql:
      if (e.rawBody.isNotEmpty) {
        imports.add('strings');
        body.write(
          '\tpayload := strings.NewReader(${_dqString(e.rawBody)})\n',
        );
        reqBodyArg = 'payload';
      }
    case BodyType.urlencoded:
      imports.add('strings');
      final encoded = _dqString(_urlEncodedString(e.formFields));
      body.write('\tpayload := strings.NewReader($encoded)\n');
      reqBodyArg = 'payload';
    case BodyType.multipart:
      comments.write(
        '\t// Build a multipart/form-data body with mime/multipart.Writer '
        '(omitted)\n\t// and set Content-Type from writer.FormDataContentType().\n',
      );
    case BodyType.binary:
      comments.write(
        '\t// Open the file at ${e.binaryPath ?? ''} and pass it as the request body.\n',
      );
  }

  final b = StringBuffer('package main\n\n')..write('import (\n');
  for (final i in imports.toList()..sort()) {
    b.write('\t"$i"\n');
  }
  b
    ..write(')\n\n')
    ..write('func main() {\n')
    ..write('\turl := ${_dqString(e.url)}\n')
    ..write('\tmethod := "${e.method}"\n\n');
  if (body.isNotEmpty) {
    b
      ..write(body.toString())
      ..write('\n');
  }
  if (comments.isNotEmpty) b.write(comments.toString());
  b
    ..write('\tclient := &http.Client{}\n')
    ..write('\treq, err := http.NewRequest(method, url, $reqBodyArg)\n')
    ..write('\tif err != nil {\n\t\tpanic(err)\n\t}\n');
  e.headersForFormEncoder().forEach((k, v) {
    b.write('\treq.Header.Add(${_dqString(k)}, ${_dqString(v)})\n');
  });
  b
    ..write('\n\tres, err := client.Do(req)\n')
    ..write('\tif err != nil {\n\t\tpanic(err)\n\t}\n')
    ..write('\tdefer res.Body.Close()\n\n')
    ..write('\tbody, _ := io.ReadAll(res.Body)\n')
    ..write('\tfmt.Println(string(body))\n')
    ..write('}');
  return b.toString();
}
