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
        b.write(" \\\n  --data '${_shellSq(e.rawBody)}'");
      }
    case BodyType.urlencoded:
      b.write(" \\\n  --data '${_shellSq(_urlEncodedString(e.formFields))}'");
    case BodyType.multipart:
      for (final f in e.formFields) {
        if (f.name.isEmpty) continue;
        if (f.isFile) {
          b.write(
            " \\\n  --form '${_shellSq('${f.name}=@${f.filePath ?? ''}')}'",
          );
        } else {
          // --form-string, not --form: curl reinterprets a leading @/< as
          // a file reference and a `;type=`/`;filename=` suffix as a hint
          // in --form values, while the real send path posts the literal
          // text — the exported snippet must match the wire.
          b.write(
            " \\\n  --form-string '${_shellSq('${f.name}=${f.value}')}'",
          );
        }
      }
    case BodyType.binary:
      b.write(" \\\n  --data-binary '@${_shellSq(e.binaryPath ?? '')}'");
  }
  return b.toString();
}
