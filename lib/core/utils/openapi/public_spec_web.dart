// Fetch a confirmed document with no application or browser cookies,
// redirects, referrer or implicit follow-up requests.
import 'dart:js_interop';

import 'package:web/web.dart' as web;

Future<String> fetchPublicSpec(String url) async {
  final response = await web.window
      .fetch(
        url.toJS,
        web.RequestInit(
          credentials: 'omit',
          redirect: 'error',
          referrerPolicy: 'no-referrer',
          mode: 'cors',
        ),
      )
      .toDart;
  if (!response.ok) throw const FormatException();
  return (await response.text().toDart).toDart;
}
