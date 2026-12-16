// A bounded per-session event buffer. Concurrent long polls do not reserve
// the editing lock. No response, frame content or script output is retained.
import 'dart:async';

import 'package:getman/features/mcp/domain/agent_server.dart';

typedef AgentChange = ({String event, String? tab, int? status});

class AgentEvents {
  AgentEvents(Stream<AgentChange> changes) {
    _input = changes.listen((change) {
      if (_closed) return;
      final data = <String, Object?>{
        'cursor': ++cursor,
        'event': change.event,
        'tab': change.tab,
        if (change.status != null) 'status': change.status,
      };
      _recent.add(data);
      if (_recent.length > 128) _recent.removeAt(0);
      _events.add(data);
    });
  }
  late final StreamSubscription<AgentChange> _input;
  final List<AgentJson> _recent = [];
  final _events = StreamController<AgentJson>.broadcast();
  int cursor = 0;
  int _waiting = 0;
  bool _closed = false;

  Future<AgentJson> wait(AgentJson args) async {
    if (_closed || _waiting >= 12) return {'error': 'Wait unavailable'};
    final after = args['after'] as int? ?? cursor;
    if (after > cursor ||
        _recent.isNotEmpty && after < (_recent.first['cursor']! as int) - 1) {
      return {'error': 'Cursor expired', 'cursor': cursor};
    }
    bool matches(AgentJson e) =>
        (e['cursor']! as int) > after &&
        (args['event'] == null || args['event'] == e['event']) &&
        (args['tab'] == null || args['tab'] == e['tab']);
    for (final e in _recent) {
      if (matches(e)) return e;
    }
    final duration = Duration(
      milliseconds: (args['timeoutMs'] as int? ?? 15000).clamp(0, 25000),
    );
    if (duration == Duration.zero) return {'timeout': true, 'cursor': cursor};
    _waiting++;
    final done = Completer<AgentJson>();
    void finish(AgentJson e) {
      if (!done.isCompleted) done.complete(e);
    }

    final subscription = _events.stream
        .where(matches)
        .listen(finish, onDone: () => finish({'error': 'Session ended'}));
    final timer = Timer(
      duration,
      () => finish({'timeout': true, 'cursor': cursor}),
    );
    try {
      return await done.future;
    } finally {
      timer.cancel();
      await subscription.cancel();
      _waiting--;
    }
  }

  Future<void> close() async {
    _closed = true;
    await _events.close();
    await _input.cancel();
    _recent.clear();
  }
}
