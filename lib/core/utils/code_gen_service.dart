// Generates copy-pasteable request snippets (cURL, JavaScript fetch, Node
// axios, Python requests, Go net/http, Java OkHttp) from a request config,
// resolving {{vars}}, auth, and body-type content-type the same way the send
// path does.
//
// Gotchas: a new CodeGenTarget enum value automatically appears in
// code_export_dialog.dart (it iterates CodeGenTarget.values) — no dialog
// edit needed. All six emitters build over a shared private _Effective
// (vars resolved, auth applied, content-type set) computed once in
// _effective(), so per-language formatting can't drift from what an actual
// SEND puts on the wire. CurlUtils.generate() is a one-line delegate into
// this service's curl emitter (single source of truth for code generation).

import 'dart:convert';

import 'package:getman/core/domain/auth_application.dart';
import 'package:getman/core/domain/entities/body_type.dart';
import 'package:getman/core/domain/entities/multipart_field_entity.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/utils/body_type_utils.dart';
import 'package:getman/core/utils/header_utils.dart';
import 'package:getman/core/utils/http_url.dart';
import 'package:getman/core/utils/url_query_utils.dart';

/// Target language for generated request code.
enum CodeGenTarget {
  curl('cURL'),
  jsFetch('JavaScript — fetch'),
  nodeAxios('Node.js — axios'),
  pythonRequests('Python — requests'),
  goNetHttp('Go — net/http'),
  javaOkHttp('Java — OkHttp');

  const CodeGenTarget(this.label);

  final String label;
}

/// Generates copy-pasteable request snippets from a request config. The
/// generated code mirrors what an actual SEND would put on the wire: pass a
/// `resolve` backed by the active environment (+ collection) variables so the
/// recipient — who has no access to the user's environment — gets a runnable
/// snippet with concrete values. The default identity resolver leaves
/// `{{env vars}}` verbatim. Reflects auth (bearer/basic/api-key) and the chosen
/// body type. Pure — depends only on core/domain.
class CodeGenService {
  CodeGenService._();

  static String generate(
    HttpRequestConfigEntity config,
    CodeGenTarget target, {
    String Function(String value) resolve = _identity,
  }) {
    final eff = _effective(config, resolve);
    final code = _generate(eff, target);
    if (config.scripts.isEmpty) return code;
    final comment =
        target == CodeGenTarget.curl || target == CodeGenTarget.pythonRequests
        ? '#'
        : '//';
    return '$comment $scriptsOmittedWarning\n$code';
  }

  static const scriptsOmittedWarning =
      'Scripts are not included in generated code';

  static String _generate(_Effective eff, CodeGenTarget target) {
    switch (target) {
      case CodeGenTarget.curl:
        return _curl(eff);
      case CodeGenTarget.jsFetch:
        return _fetch(eff);
      case CodeGenTarget.nodeAxios:
        return _nodeAxios(eff);
      case CodeGenTarget.pythonRequests:
        return _python(eff);
      case CodeGenTarget.goNetHttp:
        return _goNetHttp(eff);
      case CodeGenTarget.javaOkHttp:
        return _javaOkHttp(eff);
    }
  }

  // ---- effective request (vars resolved, auth applied, content-type) ----

  static _Effective _effective(
    HttpRequestConfigEntity config,
    String Function(String value) resolve,
  ) {
    // Resolve header VALUES (not keys) — same scope as the send path
    // (TabsRepositoryImpl.sendRequest / RequestSerializer). enabledHeaders
    // drops user-disabled rows (B1), mirroring the send skip for all six
    // targets at once (every emitter reads this map).
    final headers = <String, String>{
      for (final e in config.enabledHeaders.entries) e.key: resolve(e.value),
    };
    var url = withHttpScheme(resolve(config.url));

    // Same auth decision as the send path (auth_application.dart); credential
    // values flow through the same resolver. hasQueryParam checks the
    // effective (resolved) URL's own query so a hand-written same-name param
    // wins over a query-located api-key — mirroring the send path's skip.
    final existingParams = UrlQueryUtils.parseQuery(url);
    final auth = resolveAuthApplication(
      auth: config.authConfig,
      currentHeaders: headers,
      resolve: resolve,
      hasQueryParam: (name) => existingParams.any((p) => p.key == name),
    );
    headers.addAll(auth.headers);
    final apiKeyQuery = auth.queryParam;
    if (apiKeyQuery != null) {
      final sep = url.contains('?') ? '&' : '?';
      final name = Uri.encodeComponent(apiKeyQuery.key);
      final value = Uri.encodeComponent(apiKeyQuery.value);
      url += '$sep$name=$value';
    }

    // Mirror the send pipeline's content-type handling. An EMPTY raw body
    // sends no data, so Dio implies no Content-Type for it — skip the raw rule
    // then. multipart: the wire carries `multipart/form-data; boundary=…`
    // (Dio), so the effective map carries the boundary-less type; emitters
    // whose form encoder would be broken by an explicit header drop it.
    if (config.bodyType != BodyType.raw || config.body.isNotEmpty) {
      BodyTypeUtils.applyContentType(headers, config.bodyType);
    }
    if (config.bodyType == BodyType.multipart) {
      HeaderUtils.setHeader(
        headers,
        BodyTypeUtils.contentTypeHeader,
        BodyTypeUtils.defaultContentType(BodyType.multipart)!,
      );
    }

    // Resolve form-field names + values (binary file paths stay local).
    final formFields = [
      for (final f in config.formFields)
        f.copyWith(name: resolve(f.name), value: resolve(f.value)),
    ];

    return _Effective(
      method: config.method,
      url: url,
      headers: headers,
      bodyType: config.bodyType,
      rawBody: config.bodyType == BodyType.graphql
          ? _graphqlEnvelope(
              resolve(config.body),
              resolve(config.graphqlVariables),
            )
          : resolve(config.body),
      formFields: formFields,
      binaryPath: config.bodyFilePath,
    );
  }

  /// Default resolver: pass `{{vars}}` through verbatim (template output).
  static String _identity(String value) => value;

  /// Builds the GraphQL wire body `{"query":...,"variables":...}` as a JSON
  /// string. Lenient (code-gen never fails): invalid/blank variables → `{}`.
  static String _graphqlEnvelope(String query, String variablesText) {
    Object? variables = const <String, dynamic>{};
    final t = variablesText.trim();
    if (t.isNotEmpty) {
      try {
        variables = jsonDecode(t);
      } on FormatException {
        variables = const <String, dynamic>{};
      }
    }
    return jsonEncode(<String, dynamic>{
      'query': query,
      'variables': variables,
    });
  }

  // ---- cURL ----

  static String _curl(_Effective e) {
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

  // ---- JS fetch ----

  static String _fetch(_Effective e) {
    final b = StringBuffer();
    final opts = StringBuffer()..write("  method: '${e.method}',\n");
    final headers = e.headersForFormEncoder();
    if (headers.isNotEmpty) {
      opts.write('  headers: {\n');
      _writeHeaders(opts, headers, '    ');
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
          '  body: new URLSearchParams(${_jsObject(e.formFields)}),\n',
        );
      case BodyType.multipart:
        b.write(
          '// Content-Type (with the multipart boundary) is set by fetch.\n'
          'const form = new FormData();\n',
        );
        for (final f in e.formFields) {
          if (f.name.isEmpty) continue;
          if (f.isFile) {
            b.write(
              "// form.append('${f.name}', /* File for ${f.filePath ?? ''} */);\n",
            );
          } else {
            b.write("form.append('${_sq(f.name)}', '${_sq(f.value)}');\n");
          }
        }
        opts.write('  body: form,\n');
      case BodyType.binary:
        b.write(
          '// Attach the file at ${e.binaryPath ?? ''} as the request body.\n',
        );
    }
    b
      ..write("fetch('${_sq(e.url)}', {\n")
      ..write(opts.toString())
      ..write('});');
    return b.toString();
  }

  // ---- Python requests ----

  static String _python(_Effective e) {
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

  // ---- Node.js axios ----

  static String _nodeAxios(_Effective e) {
    final pre = StringBuffer();
    final opts = StringBuffer()
      ..write("  method: '${e.method}',\n")
      ..write("  url: '${_sq(e.url)}',\n");

    final isMultipart = e.bodyType == BodyType.multipart;
    if (e.headers.isNotEmpty || isMultipart) {
      opts.write('  headers: {\n');
      _writeHeaders(opts, e.headers, '    ');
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
          '  data: new URLSearchParams(${_jsObject(e.formFields)}),\n',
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
        if (f.name.isEmpty) continue;
        if (f.isFile) {
          pre.write(
            "// form.append('${f.name}', fs.createReadStream('${f.filePath ?? ''}'));\n",
          );
        } else {
          pre.write("form.append('${_sq(f.name)}', '${_sq(f.value)}');\n");
        }
      }
    } else if (e.bodyType == BodyType.binary) {
      pre.write(
        '// Read the file at ${e.binaryPath ?? ''} (e.g. fs.readFileSync) and set it as `data`.\n',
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

  // ---- Go net/http ----

  static String _goNetHttp(_Effective e) {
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

  // ---- Java OkHttp ----

  static String _javaOkHttp(_Effective e) {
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

  // ---- helpers ----

  /// Writes `'key': 'value',` lines (single-quoted, escaped) at [indent].
  static void _writeHeaders(
    StringBuffer buffer,
    Map<String, String> headers,
    String indent,
  ) {
    headers.forEach(
      (k, v) => buffer.write("$indent'${_sq(k)}': '${_sq(v)}',\n"),
    );
  }

  static String _contentTypeOf(Map<String, String> headers, String fallback) {
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == 'content-type') return entry.value;
    }
    return fallback;
  }

  /// Form-encodes name/value pairs exactly like the send path does (Dio's
  /// transformer uses `Uri.encodeQueryComponent`) — the raw concatenation
  /// diverged from the wire bytes and let a value like `a b&admin=true`
  /// inject a second parameter into the generated curl/Go snippet.
  static String _urlEncodedString(List<MultipartFieldEntity> fields) {
    String pair(MultipartFieldEntity f) =>
        '${Uri.encodeQueryComponent(f.name)}'
        '=${Uri.encodeQueryComponent(f.value)}';
    return [
      for (final f in fields)
        if (!f.isFile && f.name.isNotEmpty) pair(f),
    ].join('&');
  }

  static String _jsObject(List<MultipartFieldEntity> fields) {
    final entries = [
      for (final f in fields)
        if (!f.isFile && f.name.isNotEmpty)
          "'${_sq(f.name)}': '${_sq(f.value)}'",
    ];
    return '{ ${entries.join(', ')} }';
  }

  static String _pyObject(List<MultipartFieldEntity> fields) {
    final entries = [
      for (final f in fields)
        if (!f.isFile && f.name.isNotEmpty)
          "'${_sq(f.name)}': '${_sq(f.value)}'",
    ];
    return '{${entries.join(', ')}}';
  }

  /// Shared escaper: backslash first (so it isn't double-processed), then
  /// newline, then the delimiting [quote] character.
  static String _escape(String v, String quote) => v
      .replaceAll(r'\', r'\\')
      .replaceAll('\n', r'\n')
      .replaceAll(quote, '\\$quote');

  /// Escapes a value for embedding inside a `'...'` literal in JS/Python.
  static String _sq(String v) => _escape(v, "'");

  /// POSIX single-quote escaping for shell (curl): a literal `'` becomes the
  /// `'\''` idiom (close, escaped quote, reopen). Newlines are literal inside
  /// single quotes, so they're left as-is.
  static String _shellSq(String v) => v.replaceAll("'", r"'\''");

  /// A JS string literal. Multiline payloads use a JSON-encoded double-quoted
  /// literal (so embedded backticks / `\${...}` can't form a template literal);
  /// single-line uses a simple single-quoted literal.
  static String _jsString(String v) =>
      v.contains('\n') ? jsonEncode(v) : "'${_sq(v)}'";

  /// A Python string literal. Multiline payloads use a JSON-encoded
  /// double-quoted literal (valid Python — so an embedded `'''` can't break
  /// it); single-line uses a simple single-quoted literal.
  static String _pyString(String v) =>
      v.contains('\n') ? jsonEncode(v) : "'${_sq(v)}'";

  /// A double-quoted string literal valid in Go and Java. Multiline payloads
  /// use a JSON-encoded literal (its escapes are a compatible subset);
  /// single-line uses a simple double-quoted literal.
  static String _dqString(String v) =>
      v.contains('\n') ? jsonEncode(v) : '"${_dq(v)}"';

  /// Escapes a value for embedding inside a `"..."` literal.
  static String _dq(String v) => _escape(v, '"');
}

class _Effective {
  _Effective({
    required this.method,
    required this.url,
    required this.headers,
    required this.bodyType,
    required this.rawBody,
    required this.formFields,
    required this.binaryPath,
  });
  final String method;
  final String url;
  final Map<String, String> headers;
  final BodyType bodyType;
  final String rawBody;
  final List<MultipartFieldEntity> formFields;
  final String? binaryPath;

  /// [headers] minus Content-Type when the body is multipart — for targets
  /// (fetch, requests, net/http) whose form encoder sets the header WITH the
  /// boundary itself; an explicit boundary-less header would override it and
  /// break the upload. curl appends the boundary to an explicit header and
  /// axios spreads form.getHeaders() after ours, so those keep the row.
  Map<String, String> headersForFormEncoder() => bodyType != BodyType.multipart
      ? headers
      : {
          for (final e in headers.entries)
            if (e.key.toLowerCase() != 'content-type') e.key: e.value,
        };
}
