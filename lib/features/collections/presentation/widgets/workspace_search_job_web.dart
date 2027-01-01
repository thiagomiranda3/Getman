// Browser search shares the UI thread. Post an empty local message to
// let the browser service input between slices without chaining timers.
import 'dart:async';
import 'dart:js_interop';

import 'package:getman/features/collections/domain/logic/workspace_search.dart';
import 'package:web/web.dart' as web;

Future<List<SearchHit>?> runWorkspaceSearch(
  WorkspaceQuery input, {
  required bool Function() current,
}) => searchWorkspaceInSlices(input, current: current, yieldControl: _nextTurn);

Future<void> _nextTurn() async {
  final channel = web.MessageChannel();
  try {
    final next = Completer<void>();
    channel.port1.onmessage = ((web.MessageEvent _) => next.complete()).toJS;
    channel.port2.postMessage(null);
    await next.future;
  } finally {
    channel.port1.close();
    channel.port2.close();
  }
}
