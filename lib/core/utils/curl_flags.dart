// Supported cURL flag spellings, ignored options and short bundles.
// Keep the option tables separate from HTTP request construction.
abstract final class CurlFlags {
  /// Value-taking flags we don't model. Their argument is consumed and
  /// discarded so it isn't mistaken for the URL — _looksLikeUrl accepts bare
  /// domain-ish tokens, so an unconsumed value steals the URL slot and the
  /// real URL (arriving second) is dropped (`curl -c cookies.txt https://…`
  /// imported with url == 'cookies.txt'; `--oauth2-bearer eyJhbG.ciOiJI.x`
  /// imported the JWT as the URL). Sorted by long-flag name, each short
  /// alias directly before its long form. Flags UNLISTED here still can't
  /// steal the slot outright: seeing any unknown dash-flag flips the parse
  /// loop into requiring an explicit scheme on the URL token.
  static const skippedValues = {
    '--abstract-unix-socket',
    '--alt-svc',
    '--aws-sigv4',
    '--cacert',
    '--capath',
    '-E',
    '--cert',
    '--cert-type',
    '--ciphers',
    '-K',
    '--config',
    '--connect-timeout',
    '--connect-to',
    '-C',
    '--continue-at',
    '-c',
    '--cookie-jar',
    '--crlfile',
    '--curves',
    '--dns-interface',
    '--dns-ipv4-addr',
    '--dns-ipv6-addr',
    '--dns-servers',
    '--doh-url',
    '-D',
    '--dump-header',
    '--etag-compare',
    '--etag-save',
    '--expect100-timeout',
    '--happy-eyeballs-timeout-ms',
    '--hostpubmd5',
    '--hostpubsha256',
    '--interface',
    '--keepalive-time',
    '--key',
    '--key-type',
    '--limit-rate',
    '--local-port',
    '--login-options',
    '--mail-auth',
    '--mail-from',
    '--mail-rcpt',
    '--max-filesize',
    '--max-redirs',
    '-m',
    '--max-time',
    '--netrc-file',
    '--noproxy',
    // The bearer token is itself domain-ish (`a.b.c` JWT shape), so before
    // this entry it won the URL slot over the real URL.
    '--oauth2-bearer',
    '-o',
    '--output',
    '--output-dir',
    '--pass',
    '--pinnedpubkey',
    '--proto',
    '--proto-default',
    '--proto-redir',
    '-x',
    '--proxy',
    '--proxy-cacert',
    '--proxy-capath',
    '--proxy-cert',
    '--proxy-cert-type',
    '--proxy-ciphers',
    '--proxy-crlfile',
    '--proxy-header',
    '--proxy-key',
    '--proxy-key-type',
    '--proxy-pass',
    '--proxy-pinnedpubkey',
    '--proxy-service-name',
    '--proxy-tls13-ciphers',
    '--proxy-tlsauthtype',
    '--proxy-tlspassword',
    '--proxy-tlsuser',
    '-U',
    '--proxy-user',
    '--proxy1.0',
    '-r',
    '--range',
    '--request-target',
    '--resolve',
    '--retry',
    '--retry-delay',
    '--retry-max-time',
    '--socks4',
    '--socks4a',
    '--socks5',
    '--socks5-hostname',
    '-Y',
    '--speed-limit',
    '-y',
    '--speed-time',
    '--stderr',
    '-t',
    '--telnet-option',
    '--tftp-blksize',
    '-z',
    '--time-cond',
    '--tls-max',
    '--tls13-ciphers',
    '--tlsauthtype',
    '--tlspassword',
    '--tlsuser',
    '--trace',
    '--trace-ascii',
    '--unix-socket',
    '--url-query',
    '--variable',
    '-w',
    '--write-out',
  };

  /// No-value flags we recognize and deliberately ignore. Being listed here
  /// keeps them from tripping the unknown-flag URL guard in the parse loop
  /// (an unknown flag might be value-taking, so after one appears a bare
  /// domain token can no longer be trusted as the URL). curl's `--no-<opt>`
  /// negation forms are matched by prefix at the call site, not listed.
  static const ignoredBooleans = {
    '-#',
    '--progress-bar',
    '-0',
    '--http1.0',
    '--http1.1',
    '--http2',
    '--http2-prior-knowledge',
    '--http3',
    '--http3-only',
    '-1',
    '--tlsv1',
    '--tlsv1.0',
    '--tlsv1.1',
    '--tlsv1.2',
    '--tlsv1.3',
    '-2',
    '--sslv2',
    '-3',
    '--sslv3',
    '-4',
    '--ipv4',
    '-6',
    '--ipv6',
    '--anyauth',
    '--basic',
    '--digest',
    '--negotiate',
    '--ntlm',
    '--ntlm-wb',
    '--compressed',
    '--tr-encoding',
    '--create-dirs',
    '--crlf',
    '-q',
    '--disable',
    '--disallow-username-in-url',
    '--doh-cert-status',
    '--doh-insecure',
    '-f',
    '--fail',
    '--fail-early',
    '--fail-with-body',
    '--false-start',
    '-g',
    '--globoff',
    '--haproxy-protocol',
    '-i',
    '--include',
    '-k',
    '--insecure',
    '-j',
    '--junk-session-cookies',
    '-L',
    '--location',
    '--location-trusted',
    '-n',
    '--netrc',
    '--netrc-optional',
    '-N',
    '--no-buffer',
    '-Z',
    '--parallel',
    '--parallel-immediate',
    '--path-as-is',
    '--post301',
    '--post302',
    '--post303',
    '-J',
    '--remote-header-name',
    '-O',
    '--remote-name',
    '--remote-name-all',
    '-R',
    '--remote-time',
    '--retry-all-errors',
    '--retry-connrefused',
    '-s',
    '--silent',
    '-S',
    '--show-error',
    '--ssl',
    '--ssl-no-revoke',
    '--ssl-reqd',
    '--ssl-revoke-best-effort',
    '--styled-output',
    '--tcp-fastopen',
    '--tcp-nodelay',
    '--trace-time',
    '-v',
    '--verbose',
    '--xattr',
  };

  /// Splits an argument into (flag, inlineValue): a long flag's `=value`
  /// (`--header=X: y`) or a short flag's glued value (`-XPOST` ->
  /// (`-X`, `POST`)). Fully-known short bundles never arrive here —
  /// [expandShortBundle] breaks them apart before dispatch — so a
  /// multi-letter short token whose first letter is NOT value-taking is a
  /// bundle with an unknown letter and passes through whole, landing in the
  /// parse loop's unknown-flag arm. Plain tokens pass through with a null
  /// inline value.
  static (String, String?) splitFlag(String raw) {
    if (raw.startsWith('--')) {
      final eq = raw.indexOf('=');
      if (eq == -1) return (raw, null);
      return (raw.substring(0, eq), raw.substring(eq + 1));
    }
    if (raw.length > 2 &&
        raw.startsWith('-') &&
        _gluedShortFlags.contains(raw[1])) {
      return ('-${raw[1]}', raw.substring(2));
    }
    return (raw, null);
  }

  /// Pre-expands a fully-known short-flag bundle into individual flags
  /// processed in order. Every letter must be a known single-letter flag:
  /// ignored booleans ([ignoredBooleans]), modeled booleans
  /// (-I and -G) and at most one TRAILING value-taking letter
  /// from [_gluedShortFlags], which keeps its glued remainder (`-sXPOST` ->
  /// `-s` + `-XPOST`) or, bare (`-sX POST`, `-sH 'K: v'`), takes the next
  /// token via the caller — exactly like an unbundled short flag. So `-Is`
  /// -> `-I -s` (HEAD), `-Gd` -> `-G -d` (query fold), `-fsSL` -> four
  /// ignored booleans. Anything else — long flags, plain tokens, and
  /// notably a bundle containing an UNKNOWN letter — comes back as a single
  /// element, unchanged: the whole token then reads as one unknown flag in
  /// the parse loop (engaging the URL scheme guard) rather than silently
  /// applying a partial prefix.
  static List<String> expandShortBundle(String raw) {
    if (raw.length <= 2 || !raw.startsWith('-') || raw.startsWith('--')) {
      return [raw];
    }
    final flags = <String>[];
    for (var i = 1; i < raw.length; i++) {
      final letter = raw[i];
      if (ignoredBooleans.contains('-$letter') ||
          letter == 'I' ||
          letter == 'G') {
        flags.add('-$letter');
        continue;
      }
      if (_gluedShortFlags.contains(letter)) {
        // Value-taking letter: ends the bundle, keeping any glued remainder.
        flags.add('-${raw.substring(i)}');
        return flags;
      }
      return [raw]; // unknown letter: surface the whole token untouched
    }
    return flags;
  }

  /// Single-letter value-taking flags that curl accepts with a glued argument
  /// (`-XPOST`). Letters of modeled flags plus the short skip-flag letters
  /// (`o`/`x`/`m`/... ) so `-omyfile` doesn't leak its value into URL
  /// detection.
  static const _gluedShortFlags = {
    'X',
    'H',
    'd',
    'A',
    'e',
    'b',
    'u',
    'F',
    'T',
    'o',
    'x',
    'm',
    'w',
    'c',
    'C',
    'D',
    'E',
    'K',
    'r',
    't',
    'U',
    'y',
    'Y',
    'z',
  };
}
