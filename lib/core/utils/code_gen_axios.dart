// Render axios snippets from the resolved request.
part of 'package:getman/core/utils/code_gen_service.dart';

String _nodeAxios(_Effective e) {
  final pre = StringBuffer();
  final opts = StringBuffer()
    ..write("  method: '${e.method}',\n")
    ..write("  url: '${_sq(e.url)}',\n");

  final isMultipart = e.bodyType == BodyType.multipart;
  if (e.headers.isNotEmpty || isMultipart) {
    opts.write('  headers: {\n');
    _writeHeaders(opts, e.headers, '    ', javaScript: true);
    // form.getHeaders() carries the multipart boundary content-type.
    if (isMultipart) opts.write('    ...form.getHeaders(),\n');
    opts.write('  },\n');
  }

  switch (e.bodyType) {
    case BodyType.none:
      break;
    case BodyType.raw:
    case BodyType.graphql:
      if (e.rawBody.isNotEmpty) {
        opts.write('  data: ${_jsString(e.rawBody)},\n');
      }
    case BodyType.urlencoded:
      opts.write(
        '  data: new URLSearchParams(${_jsSearchParams(e.formFields)}),\n',
      );
    case BodyType.multipart:
      opts.write('  data: form,\n');
    case BodyType.binary:
      break;
  }

  if (isMultipart) {
    pre
      ..write("const FormData = require('form-data');\n")
      ..write('const form = new FormData();\n');
    for (final f in e.formFields) {
      if (f.isFile) {
        pre.write(
          "// form.append('${_sq(f.name)}', fs.createReadStream('${_sq(f.filePath ?? '')}'));\n",
        );
      } else {
        pre.write("form.append('${_sq(f.name)}', '${_sq(f.value)}');\n");
      }
    }
  } else if (e.bodyType == BodyType.binary) {
    pre.write(
      '// Read the file at ${_singleLine(e.binaryPath ?? '')} (e.g. fs.readFileSync) and set it as `data`.\n',
    );
  }

  final b = StringBuffer("const axios = require('axios');\n");
  if (pre.isNotEmpty) {
    b
      ..write('\n')
      ..write(pre.toString());
  }
  b
    ..write('\nconst options = {\n')
    ..write(opts.toString())
    ..write('};\n\n')
    ..write('axios.request(options)\n')
    ..write('  .then((res) => console.log(res.data))\n')
    ..write('  .catch((err) => console.error(err));');
  return b.toString();
}
