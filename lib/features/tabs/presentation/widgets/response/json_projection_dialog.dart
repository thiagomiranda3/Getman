// An isolated read-only projection of the response selected when the menu
// opened. No editor writes, no change to raw exports or response history.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:getman/core/theme/app_theme.dart';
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
  const new({required this.body, super.key});
  final String body;

  @override
  State<JsonProjectionDialog> createState() => _JsonProjectionDialogState();
}

class _JsonProjectionDialogState extends State<JsonProjectionDialog> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  List<ProjectionSuggestion> _keys = const [];
  Timer? _timer;
  int _revision = 0;
  JsonProjection? _result;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_schedule);
  }

  void _schedule() {
    _timer?.cancel();
    final revision = ++_revision;
    if (_keys.isNotEmpty) setState(() => _keys = const []);
    final path = _controller.text;
    final selection = _controller.selection;
    if (!selection.isCollapsed || !path.contains('.')) return;
    final input = (
      body: widget.body,
      path: path,
      caret: selection.extentOffset,
    );
    _timer = Timer(const Duration(milliseconds: 180), () async {
      final keys = input.body.length < 65536
          ? JsonPath.suggest(input)
          : await compute(JsonPath.suggest, input);
      if (mounted && revision == _revision) setState(() => _keys = keys);
    });
  }

  void _apply(ProjectionSuggestion suggestion) {
    if (!_keys.contains(suggestion)) return;
    _controller.value = TextEditingValue(
      text: suggestion.path,
      selection: TextSelection.collapsed(offset: suggestion.offset),
    );
    _focus.requestFocus();
    setState(() {
      _result = null;
      _error = false;
    });
  }

  bool _error = false;
  bool _busy = false;

  Future<void> _run() async {
    if (_busy) return;
    final path = _controller.text;
    if (path.trim().isEmpty) return;
    setState(() {
      _busy = true;
      _error = false;
      _result = null;
    });
    final input = (body: widget.body, path: path);
    JsonProjection? result;
    try {
      result = input.body.length < 65536
          ? JsonPath.project(input)
          : await compute(JsonPath.project, input);
    } on Object {
      result = null;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (_controller.text != path) return;
      _result = result;
      _error = result == null;
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final result = _result;
    return ToolDialog(
      s.editorProject,
      [
        TextField(
          autofocus: true,
          focusNode: _focus,
          controller: _controller,
          autocorrect: false,
          onChanged: (_) => setState(() {
            _result = null;
            _error = false;
          }),
          onSubmitted: (_) => _run(),
          decoration: InputDecoration(
            labelText: 'JSONPath',
            hintText: r'$.orders[*].id',
            errorText: _error ? s.editorPathError : null,
            suffixIcon: IconButton(
              icon: const Icon(Icons.search),
              tooltip: s.editorProject,
              onPressed: _busy ? null : _run,
            ),
          ),
        ),
        if (_keys.isNotEmpty)
          Wrap(
            spacing: context.appLayout.controlSpacing,
            children: [
              for (final item in _keys)
                ActionChip(
                  label: Text(item.key.isEmpty ? '""' : item.key),
                  onPressed: () => _apply(item),
                ),
            ],
          ),
        if (_busy) const LinearProgressIndicator(),
        if (result != null) ...[
          if (result.limited) Text(s.editorPathLimit),
          if (result.count == 0 && !result.limited) Text(s.editorPathEmpty),
          if (result.count > 0) ...[
            Text(result.count == 1 ? s.match : s.matches(result.count)),
            SelectableText(
              result.output,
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
            source: result,
            builder: (copy, status) => FilledButton.icon(
              onPressed: () => copy(result.output, s.responseCopied),
              icon: Icon(
                status ?? Icons.copy_outlined,
                size: context.appLayout.smallIconSize,
              ),
              label: Text(s.copy),
            ),
          ),
      ],
    );
  }
}
