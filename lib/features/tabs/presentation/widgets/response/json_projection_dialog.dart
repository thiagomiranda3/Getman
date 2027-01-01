// An isolated read-only projection of the response selected when the menu
// opened. No editor writes, no change to raw exports or response history.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:getman/core/processing/projection_session.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/extensions/component_parts.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/copy_feedback.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/core/utils/json_path.dart';
import 'package:getman/features/tabs/presentation/widgets/tool_dialog.dart';
import 'package:getman/l10n/l10n.dart';

Future<void> showJsonProjection(BuildContext context, String id) async {
  final body = liveTab(context, id)?.response?.body;
  if (body == null) return;
  await showResponsiveDialog<void>(
    context,
    builder: (_) => JsonProjectionDialog(body: body),
  );
}

class JsonProjectionDialog extends StatefulWidget {
  const new({required this.body, this.project, this.suggest, super.key});

  final String body;
  final FutureOr<JsonProjection?> Function(({String body, String path}))?
  project;
  final FutureOr<List<ProjectionSuggestion>> Function(
    ({String body, String path, int caret}),
  )?
  suggest;

  @override
  State<JsonProjectionDialog> createState() => _JsonProjectionDialogState();
}

// Let a running calculation finish, replacing its single waiting slot as the
// user edits. Explicit submissions never wait for speculative suggestions.
class _LatestJob {
  int revision = 0;
  AsyncCallback? _waiting;
  bool _running = false;

  void cancel() {
    revision++;
    _waiting = null;
  }

  Future<void> run<T>(
    ModalRoute<dynamic>? route,
    FutureOr<T?> Function() work,
    ValueChanged<T?> publish,
  ) async {
    final ticket = ++revision;
    _waiting = () async {
      if (route?.isActive == false) return;
      T? result;
      try {
        result = await work();
      } on Object {
        // A failed suggestion is optional. Evaluation uses the localized
        // path error. Neither should surface the source or worker details.
        result = null;
      }
      if (ticket == revision && route?.isActive != false) publish(result);
    };
    if (_running) return;
    _running = true;
    try {
      while (_waiting != null) {
        final next = _waiting!;
        _waiting = null;
        await next();
      }
    } finally {
      _running = false;
    }
  }
}

class _JsonProjectionDialogState extends State<JsonProjectionDialog> {
  late ProjectionSession _session;
  final _controller = TextEditingController();
  final _focus = FocusNode();
  final _projections = _LatestJob();
  final _suggestions = _LatestJob();
  final _presses = <int, int>{};
  int? _released;
  List<ProjectionSuggestion> _keys = const [];
  Timer? _timer;
  String _path = '';
  int _edit = 0;
  bool _suggestionsDismissed = false;
  bool _error = false;
  bool _busy = false;
  JsonProjection? _result;

  @override
  void initState() {
    super.initState();
    _session = ProjectionSession(widget.body);
    _controller.addListener(_onInput);
  }

  @override
  void didUpdateWidget(JsonProjectionDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.body == widget.body) return;
    _session.dispose();
    _session = ProjectionSession(widget.body);
    _edit++;
    _clearSuggestions();
    _projections.cancel();
    _busy = false;
    _result = null;
    _error = false;
    _suggestionsDismissed = false;
    _onInput();
  }

  void _clearSuggestions() {
    _timer?.cancel();
    _suggestions.cancel();
    _keys = const [];
  }

  void _onInput() {
    final value = _controller.value;
    final changed = value.text != _path;
    final repaint =
        _keys.isNotEmpty || (changed && (_busy || _error || _result != null));
    _clearSuggestions();
    if (changed) {
      _path = value.text;
      _edit++;
      _projections.cancel();
      _busy = false;
      _result = null;
      _error = false;
      _suggestionsDismissed = false;
    }
    if (repaint) setState(() {});
    if (_suggestionsDismissed ||
        !value.composing.isCollapsed ||
        !value.selection.isValid ||
        !value.selection.isCollapsed ||
        !_path.contains('.')) {
      return;
    }
    final input = (
      body: widget.body,
      path: _path,
      caret: value.selection.extentOffset,
    );
    _timer = Timer(const Duration(milliseconds: 180), () {
      unawaited(
        _suggestions.run<List<ProjectionSuggestion>>(
          ModalRoute.of(context),
          () =>
              widget.suggest?.call(input) ??
              _session.suggest(input.path, input.caret),
          (keys) {
            if (keys != null && keys.isNotEmpty) setState(() => _keys = keys);
          },
        ),
      );
    });
  }

  void _dismissSuggestions() {
    _clearSuggestions();
    _suggestionsDismissed = true;
  }

  bool get _current => mounted && ModalRoute.isCurrentOf(context) != false;

  void _apply(ProjectionSuggestion suggestion, int revision) {
    if (revision != _suggestions.revision || !_current) return;
    _controller.value = TextEditingValue(
      text: suggestion.path,
      selection: TextSelection.collapsed(offset: suggestion.offset),
    );
    _dismissSuggestions();
    _focus.requestFocus();
  }

  void _run() {
    if (_busy ||
        _result != null ||
        !_controller.value.composing.isCollapsed ||
        _path.trim().isEmpty ||
        !_current) {
      return;
    }
    setState(() {
      _dismissSuggestions();
      _busy = true;
      _error = false;
    });
    final input = (body: widget.body, path: _path);
    unawaited(
      _projections.run<JsonProjection>(
        ModalRoute.of(context),
        () {
          final project = widget.project;
          return project == null
              ? _session.project(input.path)
              : project(input);
        },
        (result) => setState(() {
          _busy = false;
          _result = result;
          _error = result == null;
        }),
      ),
    );
  }

  // The field can change between pointer down and up, even within a frame.
  // Keep keyboard and accessibility activation independent of pointer state.
  void _release(PointerUpEvent event) {
    _released = _presses.remove(event.pointer);
    scheduleMicrotask(() => _released = null);
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    final key = event.logicalKey;
    final escape = key == LogicalKeyboardKey.escape;
    final enter =
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter;
    if (!escape && !(enter && _focus.hasPrimaryFocus)) {
      return KeyEventResult.ignored;
    }
    if (!_controller.value.composing.isCollapsed) {
      return KeyEventResult.skipRemainingHandlers;
    }
    if (event is KeyDownEvent) {
      if (enter) {
        _run();
      } else if (_keys.isNotEmpty) {
        setState(_dismissSuggestions);
        _focus.requestFocus();
      } else {
        dismissCurrentDialog(context);
      }
    }
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _clearSuggestions();
    _projections.cancel();
    _session.dispose();
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final result = _result;
    final revision = _suggestions.revision;
    final edit = _edit;
    return Focus(
      canRequestFocus: false,
      includeSemantics: false,
      onKeyEvent: _onKey,
      child: ToolDialog(
        s.editorProject,
        [
          TextField(
            autofocus: true,
            focusNode: _focus,
            controller: _controller,
            autocorrect: false,
            textInputAction: TextInputAction.search,
            onEditingComplete: () {}, // Keep focus for the next expression.
            onSubmitted: (path) {
              if (path == _path) _run();
            },
            decoration: InputDecoration(
              labelText: 'JSONPath',
              hintText: r'$.orders[*].id',
              errorText: _error ? s.editorPathError : null,
              suffixIcon: Listener(
                onPointerDown: (event) => _presses[event.pointer] = _edit,
                onPointerCancel: (event) => _presses.remove(event.pointer),
                onPointerUp: _release,
                child: IconButton(
                  icon: _busy
                      ? _PendingSearchIcon(key: ValueKey(edit))
                      : const Icon(Icons.search),
                  tooltip: s.editorProject,
                  onPressed: _busy
                      ? null
                      : () {
                          if (_released == null || _released == _edit) _run();
                        },
                ),
              ),
            ),
          ),
          if (_keys.isNotEmpty)
            TextFieldTapRegion(
              key: ValueKey(revision),
              child: Wrap(
                spacing: context.appLayout.controlSpacing,
                children: [
                  for (final item in _keys)
                    ActionChip(
                      label: Text(item.key.isEmpty ? '""' : item.key),
                      onPressed: () => _apply(item, revision),
                    ),
                ],
              ),
            ),
          if (result != null) ...[
            if (result.limited) Text(s.editorPathLimit),
            if (result.count == 0 && !result.limited) Text(s.editorPathEmpty),
            if (result.count > 0) ...[
              Text(result.count == 1 ? s.match : s.matches(result.count)),
              SelectableText(
                result.output,
                key: ValueKey(edit),
                style: TextStyle(
                  fontFamily: context.appTypography.codeFontFamily,
                  fontSize: context.appLayout.fontSizeCode,
                ),
              ),
            ],
          ],
        ],
        actions: [
          if (result != null && result.count > 0)
            CopyFeedback(
              key: ValueKey(edit),
              source: result,
              builder: (copy, status) => FilledButton.icon(
                onPressed: () {
                  if (edit == _edit && _current) {
                    copy(result.output, s.responseCopied);
                  }
                },
                icon: Icon(
                  status ?? Icons.copy_outlined,
                  size: context.appLayout.smallIconSize,
                ),
                label: Text(s.copy),
              ),
            ),
        ],
      ),
    );
  }
}

/// The field stays put while a projection runs. Only a calculation still
/// pending after the response viewer's grace period needs a progress cue.
class _PendingSearchIcon extends StatefulWidget {
  const new({super.key});

  @override
  State<_PendingSearchIcon> createState() => _PendingSearchIconState();
}

class _PendingSearchIconState extends State<_PendingSearchIcon> {
  late final Timer _delay;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    _delay = Timer(
      const Duration(milliseconds: 250),
      () => setState(() => _visible = true),
    );
  }

  @override
  void dispose() {
    _delay.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible) return const Icon(Icons.search);
    final label = context.l10n.loadingResponse;
    return PendingMotion(
      animate: true,
      builder: (active) => active
          ? SizedBox.square(
              dimension:
                  IconTheme.of(context).size ?? context.appLayout.smallIconSize,
              child: CircularProgressIndicator(semanticsLabel: label),
            )
          : Icon(Icons.hourglass_empty, semanticLabel: label),
    );
  }
}
