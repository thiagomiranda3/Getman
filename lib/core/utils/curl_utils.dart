// Full cURL command PARSER: tokenizes a pasted `curl ...` string (handling
// shell/ANSI-C/double quoting and `\`-newline line continuations), reads its
// flags (-X/-H/-d/--data-raw/--data-urlencode/--json/-F/-u/-b/-G/-T/...), and
// resolves the method + body type into an HttpRequestConfigEntity. Powers
// the URL bar's curl-paste shortcut (see url_field.dart's `_handleUrlChanged`).
//
// Gotchas: method/body-type are INFERRED when -X/--request isn't given
// (HEAD if -I, GET if -G, PUT if -T/--upload-file, POST if any -d/-F/--json
// data, else GET); -d/--data/--data-binary/--json honor a leading `@file`
// reference while --data-raw explicitly does not (matches curl's own
// semantics). `--next` STOPS the parse — only the first request of a chained
// command is imported. Short-flag bundles whose letters are ALL known
// (`-Is`, `-fsSL`, `-sXPOST`) are pre-expanded into individual flags before
// dispatch (`CurlFlags.expandShortBundle`), so modeled letters like -I/-G keep their
// meaning anywhere in the bundle; a bundle containing any unknown letter
// stays whole and counts as one unknown flag. Once an UNKNOWN dash-flag is
// seen, a bare domain-ish token is no longer trusted as the URL (it might be
// that flag's value); an explicit http(s) scheme or localhost is required
// from there on.
// `generate()` at the bottom of this file is a one-line delegate to
// CodeGenService.generate(..., CodeGenTarget.curl) — the actual curl-string
// FORMATTING lives there, not here, so parse and generate are not
// symmetric code paths.

import 'dart:convert';

import 'package:getman/core/domain/entities/auth_config.dart';
import 'package:getman/core/domain/entities/body_type.dart';
import 'package:getman/core/domain/entities/multipart_field_entity.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/network/http_methods.dart';
import 'package:getman/core/utils/body_type_utils.dart';
import 'package:getman/core/utils/code_gen_service.dart';
import 'package:getman/core/utils/curl_flags.dart';
import 'package:getman/core/utils/curl_tokenizer.dart';

class CurlUtils {
  static final RegExp _domainish = RegExp(r'^[\w.-]+\.[\w.-]+');
  static final RegExp _hostPort = RegExp(r'^[\w.-]+:\d+');
  static final _nonAscii = RegExp(r'[^\x00-\x7f]+');
  static final _quotedFormPath = RegExp(
    r'^"((?:[^"\\]|\\.)*)"(?:;|$)',
    dotAll: true,
  );
  static final _commandStart = RegExp(r'^curl\s', caseSensitive: false);
  static final _scriptNotice = RegExp(
    '^\\s*# ${RegExp.escape(CodeGenService.scriptsOmittedWarning)}'
    r"\r?\n(?=curl --request \S+ \\\r?\n  --url ')",
  );

  /// Classify a trimmed snippet by prefix only. Getman's own notice must be
  /// followed by its generated request line. Skip no other comments or text.
  static bool looksLikeCommand(String input) =>
      _commandStart.hasMatch(input) || _scriptNotice.hasMatch(input);

  /// Parses a curl command into an [HttpRequestConfigEntity]. Returns null only
  /// when [curl] clearly isn't a curl invocation or carries no URL. Never
  /// throws — unknown flags are tolerated.
  static HttpRequestConfigEntity? parse(String curl, {required String id}) {
    // Tokenize first; the first token tells us whether this really is a curl
    // invocation. The tokenizer handles leading whitespace, shell quoting, and
    // `\`-newline line continuations.
    final start = _scriptNotice.matchAsPrefix(curl)?.end ?? 0;
    final args = tokenizeCurl(curl, start: start).iterator;
    if (!args.moveNext() || args.current.toLowerCase() != 'curl') {
      return null;
    }

    final state = _CurlParseState();

    outer:
    while (args.moveNext()) {
      // Fully-known short bundles (`-Is`, `-Gd`, `-fsSL`, `-sXPOST`) expand
      // into individual flags processed in order, so modeled letters (I/G)
      // keep their meaning anywhere in the bundle; any other token comes
      // back as a single element, unchanged.
      for (final raw in CurlFlags.expandShortBundle(args.current)) {
        // Split a long flag's inline value (`--header=X: y` ->
        // (`--header`, `X: y`)) or a short flag's glued value (`-XPOST`).
        final (flag, inlineValue) = CurlFlags.splitFlag(raw);

        // Only the last flag in a bundle can consume another token.
        String? takeValue() =>
            inlineValue ?? (args.moveNext() ? args.current : null);

        if (flag == '--next' || flag == '-:') {
          // `--next` starts a SECOND independent request on the same command
          // line; merging its flags into the first corrupts both. Import the
          // first request only.
          break outer;
        }
        if (state.applyMethodOrUrlFlag(flag, takeValue) ||
            state.applyDataFlag(flag, takeValue) ||
            state.applyHeaderOrAuthFlag(flag, takeValue)) {
          continue;
        }
        if (CurlFlags.skippedValues.contains(flag)) {
          takeValue(); // consume + discard the unmodeled value
        } else if (CurlFlags.ignoredBooleans.contains(flag) ||
            flag.startsWith('--no-')) {
          // Recognized no-value flag (or curl's `--no-<option>` negation
          // form): ignore it WITHOUT engaging the unknown-flag URL guard
          // below.
        } else if (flag.startsWith('-')) {
          // Unknown flag. If it carried an inline `=value`, it's fully
          // consumed. Otherwise treat it as a boolean flag and ignore it
          // (don't swallow the next token — it might be the URL). But it
          // might really be value-taking, so stop trusting bare domain-ish
          // tokens as the URL.
          state.sawUnknownFlag = true;
        } else if (state.url.isEmpty &&
            _looksLikeUrl(raw, requireScheme: state.sawUnknownFlag)) {
          state.url = raw;
        }
      }
    }

    return _assemble(state, id);
  }

  static HttpRequestConfigEntity? _assemble(_CurlParseState state, String id) {
    final method = _clampMethod(state.inferredMethod);
    // ---- Body assembly ----
    // curl concatenates plain -d/--data values with '&'.
    var body = state.dataParts.join('&');
    var url = state.url;

    // -G turns accumulated data into the query string.
    if (state.forceGet && body.isNotEmpty) {
      final sep = url.contains('?') ? '&' : '?';
      url = '$url$sep$body';
      body = '';
    }

    if (url.isEmpty) return null;

    // ---- Body type resolution ----
    final bodyType = _resolveBodyType(
      headers: state.headers,
      body: body,
      hasForm: state.hasForm,
      hasData: state.hasData && !state.forceGet,
      bodyFilePath: state.bodyFilePath,
      // --data-urlencode is an explicit pre-encoded value: keep it raw so the
      // body editor shows it verbatim instead of re-splitting into form rows.
      preferRaw: state.urlencodeData,
    );

    // For urlencoded bodies, surface the k=v pairs as form rows so the FORM
    // editor shows them; keep `body` empty so the serializer reads formFields.
    var resolvedBody = body;
    var resolvedFields = state.formFields;
    if (bodyType == BodyType.urlencoded && !state.hasForm) {
      resolvedFields = _formFieldsFromUrlEncoded(body);
      resolvedBody = '';
    } else if (bodyType == BodyType.binary) {
      resolvedBody = '';
    }

    return HttpRequestConfigEntity(
      id: id,
      method: method,
      url: url,
      // A pasted `-d '{…}'` rarely carries -H Content-Type; materialize the
      // row the body type implies so the HEADERS tab and code-gen show it.
      headers: BodyTypeUtils.withDefaultContentType(state.headers, bodyType),
      body: resolvedBody,
      auth: state.auth,
      bodyType: bodyType,
      formFields: resolvedFields,
      bodyFilePath: state.bodyFilePath,
    );
  }

  /// Decides the [BodyType] from the available signals. JSON content (explicit
  /// header or parseable body) and any other free-form payload land as `raw` so
  /// they show in the editor; clear `k=v&k=v` pairs become `urlencoded`.
  static BodyType _resolveBodyType({
    required Map<String, String> headers,
    required String body,
    required bool hasForm,
    required bool hasData,
    required String? bodyFilePath,
    required bool preferRaw,
  }) {
    if (hasForm) return BodyType.multipart;
    if (bodyFilePath != null && body.isEmpty) return BodyType.binary;
    if (!hasData) return BodyType.none;

    final contentType = _headerValue(
      headers,
      'content-type',
    )?.split(';').first.trim().toLowerCase();
    if (contentType == 'application/x-www-form-urlencoded') {
      return BodyType.urlencoded;
    }
    if (body.isEmpty) return BodyType.none;
    // A text document can also look like k=v. Guess only without a type.
    if (contentType != null && contentType.isNotEmpty) return BodyType.raw;

    if (preferRaw) return BodyType.raw;
    if (_isJson(body)) return BodyType.raw;
    if (_looksUrlEncoded(body)) return BodyType.urlencoded;
    return BodyType.raw;
  }

  /// `a=1&b=2` -> two text form rows. Values are URL-decoded best-effort.
  static List<MultipartFieldEntity> _formFieldsFromUrlEncoded(String body) {
    final fields = <MultipartFieldEntity>[];
    for (final pair in body.split('&')) {
      if (pair.isEmpty) continue;
      final eq = pair.indexOf('=');
      final name = eq == -1 ? pair : pair.substring(0, eq);
      final value = eq == -1 ? '' : pair.substring(eq + 1);
      fields.add(
        MultipartFieldEntity(
          name: _tryDecodeComponent(name),
          value: _tryDecodeComponent(value),
        ),
      );
    }
    return fields;
  }

  /// `name=value` / `name=@file` (and `@file;type=...` style hints, ignored
  /// beyond the path) -> a multipart field row. Returns null if there's no `=`.
  static MultipartFieldEntity? _parseFormField(
    String spec, {
    required bool literal,
  }) {
    final eq = spec.indexOf('=');
    if (eq == -1) return null;
    final name = spec.substring(0, eq);
    final rest = spec.substring(eq + 1);
    if (!literal && (rest.startsWith('@') || rest.startsWith('<'))) {
      return MultipartFieldEntity(
        name: name,
        isFile: true,
        filePath: _formPath(rest.substring(1)),
      );
    }
    return MultipartFieldEntity(name: name, value: rest);
  }

  // The generator quotes punctuation inside the form value, independently
  // of shell quoting. Only a semicolon outside that path begins a hint.
  static String _formPath(String source) {
    final quoted = _quotedFormPath.matchAsPrefix(source)?[1];
    if (quoted != null) {
      return quoted.replaceAll(r'\"', '"').replaceAll(r'\\', r'\');
    }
    final semi = source.indexOf(';');
    return semi == -1 ? source : source.substring(0, semi);
  }

  /// `-u user:pass` -> a structured basic-auth map. The serializer derives the
  /// `Authorization` header at send time, so we never emit one here (matches
  /// the OpenAPI importer + the send pipeline's auth handling).
  static Map<String, String> _basicAuthFromUserArg(String userArg) {
    final colon = userArg.indexOf(':');
    final username = colon == -1 ? userArg : userArg.substring(0, colon);
    final password = colon == -1 ? '' : userArg.substring(colon + 1);
    return AuthConfig(
      type: AuthType.basic,
      username: username,
      password: password,
    ).toMap();
  }

  /// Splits a `Key: Value` header string on the first colon (trimming both).
  static void _addHeader(Map<String, String> headers, String headerStr) {
    final colonIndex = headerStr.indexOf(':');
    if (colonIndex == -1) return;
    final key = headerStr.substring(0, colonIndex).trim();
    final value = headerStr.substring(colonIndex + 1).trim();
    if (key.isEmpty) return;
    headers[key] = value;
  }

  static String _clampMethod(String method) {
    final upper = method.toUpperCase();
    if (HttpMethods.all.contains(upper)) return upper;
    if (_extendedMethods.contains(upper)) return upper;
    return 'GET';
  }

  /// Verbs beyond HttpMethods.all that [_clampMethod] keeps verbatim:
  /// HEAD/OPTIONS (curl verbs we infer ourselves) plus the common extended
  /// family (cache purge + WebDAV + report/search/query) — parity with the
  /// Postman importer, which stores arbitrary methods verbatim. Anything
  /// else (typos, corrupt tokens) still clamps to GET: the entity stores a
  /// free string, but the URL bar's method dropdown
  /// (request_kind_method_selector.dart) only lists HttpMethods.all and
  /// asserts on values outside its items, so arbitrary strings stay fenced
  /// to this deliberate, Postman-parity set.
  static const _extendedMethods = {
    'HEAD',
    'OPTIONS',
    'PURGE',
    'PROPFIND',
    'MKCOL',
    'COPY',
    'MOVE',
    'LOCK',
    'UNLOCK',
    'REPORT',
    'SEARCH',
    'QUERY',
  };

  static bool _isJson(String body) {
    final trimmed = body.trim();
    if (trimmed.isEmpty) return false;
    if (!(trimmed.startsWith('{') ||
        trimmed.startsWith('[') ||
        trimmed.startsWith('"'))) {
      return false;
    }
    try {
      jsonDecode(trimmed);
      return true;
    } on FormatException {
      return false;
    }
  }

  /// True for bodies that look like `k=v&k=v` (no whitespace, has `=`).
  static bool _looksUrlEncoded(String body) {
    final trimmed = body.trim();
    if (trimmed.isEmpty || !trimmed.contains('=')) return false;
    if (trimmed.contains('\n')) return false;
    // Each `&`-segment must look like `key=...` (key non-empty, no spaces).
    for (final seg in trimmed.split('&')) {
      if (seg.isEmpty) return false;
      final eq = seg.indexOf('=');
      if (eq <= 0) return false;
      if (seg.contains(' ')) return false;
    }
    return true;
  }

  static String _tryDecodeComponent(String s) {
    if (!s.contains('%')) return s.replaceAll('+', ' ');
    // Uri.decodeQueryComponent throws ArgumentError on malformed
    // percent-escapes. Pre-validate instead of catching the Error: every `%`
    // must be followed by two hex digits, else return the verbatim segment.
    if (!_hasWellFormedPercentEscapes(s)) return s;
    try {
      // The URI decoder requires ASCII around escapes. Accept mixed input
      // without encoding its %HH sequences twice. + is space, %2B is plus.
      final encoded = s.replaceAllMapped(
        _nonAscii,
        (match) => Uri.encodeComponent(match[0]!),
      );
      return Uri.decodeQueryComponent(encoded);
    } on FormatException {
      // Complete percent escapes can still contain invalid UTF-8. Preserve
      // just this component so the other rows remain editable.
      return s;
    }
  }

  static bool _hasWellFormedPercentEscapes(String s) {
    for (var i = 0; i < s.length; i++) {
      if (s.codeUnitAt(i) != 0x25) continue; // '%'
      if (i + 2 >= s.length) return false;
      if (!isHexDigit(s.codeUnitAt(i + 1)) ||
          !isHexDigit(s.codeUnitAt(i + 2))) {
        return false;
      }
    }
    return true;
  }

  /// `name=value` -> `name=<encoded value>`; bare token -> fully encoded;
  /// a leading `=` (`=value`) -> encoded value only, the `=` is dropped (curl
  /// docs: "the preceding = symbol is not included in the data").
  static String _urlEncodeData(String data) {
    final eq = data.indexOf('=');
    if (eq == -1) return Uri.encodeComponent(data);
    if (eq == 0) return Uri.encodeComponent(data.substring(1));
    final name = data.substring(0, eq);
    final value = Uri.encodeComponent(data.substring(eq + 1));
    return '$name=$value';
  }

  static bool _hasHeader(Map<String, String> h, String name) =>
      _headerValue(h, name) != null;

  static String? _headerValue(Map<String, String> h, String name) {
    final l = name.toLowerCase();
    for (final entry in h.entries) {
      if (entry.key.toLowerCase() == l) return entry.value;
    }
    return null;
  }

  /// True for tokens that plausibly are the request URL. With
  /// [requireScheme] (set once an unknown dash-flag has been seen — see the
  /// parse loop) only an explicit http(s) scheme or a localhost prefix
  /// qualifies, because a bare domain-ish token might be the unknown flag's
  /// value rather than the URL.
  static bool _looksLikeUrl(String s, {bool requireScheme = false}) {
    if (s.startsWith('http://') ||
        s.startsWith('https://') ||
        s.startsWith('localhost')) {
      return true;
    }
    if (requireScheme) return false;
    return _domainish.hasMatch(s) || _hostPort.hasMatch(s);
  }

  /// Generates a curl command from an [HttpRequestConfigEntity]. Delegates to
  /// [CodeGenService] so auth and body-type are reflected (single source of
  /// truth for code generation).
  static String generate(HttpRequestConfigEntity config) =>
      CodeGenService.generate(config, CodeGenTarget.curl);
}

/// Mutable accumulator for one [CurlUtils.parse] run. The parse loop feeds
/// every recognized flag through the `apply*Flag` dispatch methods below
/// (one per flag family, split out of the former single if/else-if chain so
/// each stays under the cyclomatic-complexity gate); `parse()` then reads the
/// fields for method inference and final body assembly. Behavior-identical to
/// the inline chain: the families are disjoint flag sets, so per-token
/// dispatch order between them cannot matter.
class _CurlParseState {
  String? method;
  String get inferredMethod {
    if (method != null) return method!;
    if (headRequest) return 'HEAD';
    if (forceGet) return 'GET';
    if (uploadFile) return 'PUT';
    return hasData || hasForm ? 'POST' : 'GET';
  }

  String url = '';
  final Map<String, String> headers = {};
  final List<String> dataParts = [];
  bool hasData = false; // any -d/--data* flag seen (drives POST inference)

  /// True if any data came via --data-urlencode: the user already chose the
  /// encoding, so keep it a raw body rather than re-splitting into form rows.
  bool urlencodeData = false;
  bool forceGet = false;
  bool headRequest = false;
  bool uploadFile = false; // -T/--upload-file (PUT inference)

  final List<MultipartFieldEntity> formFields = [];
  bool hasForm = false;

  String? bodyFilePath; // set by `--data-binary @file`
  Map<String, String> auth = const {};

  /// Once an UNKNOWN dash-flag is seen, it might have been value-taking and
  /// its value can look domain-ish (`--oauth2-bearer eyJ…` — the JWT would
  /// steal the URL slot). From then on only a token with an explicit scheme
  /// (or localhost) is trusted as the URL.
  bool sawUnknownFlag = false;

  void _addData(String data, {bool allowFileRef = false}) {
    hasData = true;
    // A leading `@` is a file reference for the data flags that support it
    // (-d/--data/--data-ascii and --data-binary). --data-raw explicitly
    // does NOT: curl's manual says it posts data without the special `@`
    // interpretation.
    if (allowFileRef && data.startsWith('@')) {
      bodyFilePath = data.substring(1);
      return;
    }
    dataParts.add(data);
  }

  /// Method-, upload- and URL-selection flags: -X/--request, -G/--get,
  /// -I/--head, -T/--upload-file and --url. Returns true when [flag] was one
  /// of them (handled — [takeValue] consumed the value where one is taken).
  bool applyMethodOrUrlFlag(String flag, String? Function() takeValue) {
    if (flag == '-X' || flag == '--request') {
      final v = takeValue();
      if (v != null) method = v.toUpperCase();
    } else if (flag == '-G' || flag == '--get') {
      forceGet = true;
    } else if (flag == '-I' || flag == '--head') {
      headRequest = true;
    } else if (flag == '-T' || flag == '--upload-file') {
      final v = takeValue();
      if (v != null) {
        uploadFile = true;
        bodyFilePath = v;
      }
    } else if (flag == '--url') {
      final v = takeValue();
      if (v != null && url.isEmpty) url = v;
    } else {
      return false;
    }
    return true;
  }

  /// Body-data flags: -d/--data*, --json and -F/--form/--form-string. Returns
  /// true when [flag] was one of them (handled).
  bool applyDataFlag(String flag, String? Function() takeValue) {
    if (flag == '-d' ||
        flag == '--data' ||
        flag == '--data-ascii' ||
        flag == '--data-binary') {
      // A leading `@` is a file reference curl reads from disk. Only
      // --data-raw (below) disables that interpretation.
      final v = takeValue();
      if (v != null) _addData(v, allowFileRef: true);
    } else if (flag == '--data-raw') {
      // curl disables `@`-file interpretation for --data-raw: the value
      // always posts as literal data.
      final v = takeValue();
      if (v != null) _addData(v);
    } else if (flag == '--data-urlencode') {
      final v = takeValue();
      if (v != null) {
        urlencodeData = true;
        _addData(CurlUtils._urlEncodeData(v));
      }
    } else if (flag == '--json') {
      // curl >= 7.82: `--json <data>` is shorthand for `--data <data>` +
      // `Content-Type: application/json` + `Accept: application/json`.
      // Both headers yield to an explicit -H on either side of --json
      // (a later -H overwrites; an earlier one wins via the guard here).
      // Shares -d's `@file` semantics and POST inference.
      final v = takeValue();
      if (v != null) {
        _addData(v, allowFileRef: true);
        if (!CurlUtils._hasHeader(headers, 'content-type')) {
          headers['Content-Type'] = 'application/json';
        }
        if (!CurlUtils._hasHeader(headers, 'accept')) {
          headers['Accept'] = 'application/json';
        }
      }
    } else if (flag == '-F' || flag == '--form' || flag == '--form-string') {
      final v = takeValue();
      if (v != null) {
        hasForm = true;
        final field = CurlUtils._parseFormField(
          v,
          literal: flag == '--form-string',
        );
        if (field != null) formFields.add(field);
      }
    } else {
      return false;
    }
    return true;
  }

  /// Header- and auth-shaped flags: -H/--header, -u/--user, -A/--user-agent,
  /// -e/--referer and -b/--cookie. Returns true when [flag] was one of them
  /// (handled).
  bool applyHeaderOrAuthFlag(String flag, String? Function() takeValue) {
    if (flag == '-H' || flag == '--header') {
      final v = takeValue();
      if (v != null) CurlUtils._addHeader(headers, v);
    } else if (flag == '-u' || flag == '--user') {
      final v = takeValue();
      if (v != null) auth = CurlUtils._basicAuthFromUserArg(v);
    } else if (flag == '-A' || flag == '--user-agent') {
      final v = takeValue();
      if (v != null) headers.putIfAbsent('User-Agent', () => v);
    } else if (flag == '-e' || flag == '--referer') {
      final v = takeValue();
      if (v != null) headers.putIfAbsent('Referer', () => v);
    } else if (flag == '-b' || flag == '--cookie') {
      final v = takeValue();
      // curl treats `-b name=val` (containing `=`) as a cookie; a value with
      // no `=` is a cookie *file*, which we can't read — fold both into the
      // Cookie header anyway (best effort) only when it looks like a pair.
      if (v != null &&
          v.contains('=') &&
          !CurlUtils._hasHeader(headers, 'cookie')) {
        headers['Cookie'] = v;
      }
    } else {
      return false;
    }
    return true;
  }
}
