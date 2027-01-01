// One local, disposable scratchpad shared by the sidebar and command palette.
// Only explicit paste/copy touches the clipboard. Discard stale async output.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/copy_feedback.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/core/utils/debouncer.dart';
import 'package:getman/features/developer_toolbox/domain/developer_tool.dart';
import 'package:getman/l10n/l10n.dart';

extension ToolboxItem on DeveloperTool {
  String label(AppLocalizations s) => switch (this) {
    DeveloperTool.jwt => s.toolJwt,
    DeveloperTool.base64 => 'Base64',
    DeveloperTool.base64Url => 'Base64URL',
    DeveloperTool.url => s.toolUrl,
    DeveloperTool.json => s.toolJson,
    DeveloperTool.jsonString => s.toolEscape,
    DeveloperTool.timestamp => s.toolTime,
    DeveloperTool.uuid => s.toolUuid,
    DeveloperTool.hash => s.toolHash,
    DeveloperTool.hmac => 'HMAC',
  };
  IconData get icon => switch (this) {
    DeveloperTool.jwt => Icons.key_outlined,
    DeveloperTool.base64 || DeveloperTool.base64Url => Icons.swap_horiz,
    DeveloperTool.url => Icons.link,
    DeveloperTool.json => Icons.data_object,
    DeveloperTool.jsonString => Icons.format_quote,
    DeveloperTool.timestamp => Icons.schedule,
    DeveloperTool.uuid => Icons.fingerprint,
    DeveloperTool.hash => Icons.tag,
    DeveloperTool.hmac => Icons.lock_outline,
  };
  String get keywords => switch (this) {
    DeveloperTool.hash => 'hash md5 sha1 sha256 sha512 SHA-256 SHA-512',
    DeveloperTool.hmac => 'HMAC SHA-256 SHA-512',
    DeveloperTool.timestamp => 'unix timestamp ISO 8601',
    DeveloperTool.json => 'JSON minify format',
    DeveloperTool.jsonString => 'escape unescape',
    DeveloperTool.base64 ||
    DeveloperTool.base64Url ||
    DeveloperTool.url => 'encode decode',
    _ => name,
  };
}

class DeveloperToolboxDialog extends StatefulWidget {
  const new({
    required this.run,
    super.key,
    this.initial = DeveloperTool.jwt,
    this.selection,
    this.anchor,
  });
  final RunDeveloperTool run;
  final DeveloperTool initial;
  final String? selection;
  final Offset? anchor;

  static Future<void> show(
    BuildContext context, {
    DeveloperTool initial = DeveloperTool.jwt,
    String? selection,
    Offset? anchor,
  }) {
    final run = context.read<RunDeveloperTool>();
    return showResponsiveDialog<void>(
      context,
      builder: (_) => DeveloperToolboxDialog(
        run: run,
        initial: initial,
        selection: selection,
        anchor: anchor,
      ),
    );
  }

  @override
  State<DeveloperToolboxDialog> createState() => _DeveloperToolboxDialogState();
}

class _DeveloperToolboxDialogState extends State<DeveloperToolboxDialog> {
  final _input = TextEditingController();
  final _secret = TextEditingController();
  final _debounce = Debouncer();
  late DeveloperTool _tool;
  late ToolOperation _mode;
  ToolResults _results = const {};
  bool _invalid = false;
  int _generation = 0;
  int _pasteRevision = 0;
  bool _pasteFailed = false;

  @override
  void initState() {
    super.initState();
    _tool = widget.initial;
    _input.text = widget.selection ?? '';
    // Moving the caret or changing IME composition also retires a read.
    // Neither should restart the conversion.
    _input.addListener(_cancelPaste);
    _mode = _initialMode(_tool);
    unawaited(_convert(++_generation));
  }

  void _cancelPaste() => _pasteRevision++;

  @override
  void dispose() {
    _debounce.dispose();
    _input.removeListener(_cancelPaste);
    _input.dispose();
    _secret.dispose();
    super.dispose();
  }

  Future<void> _convert(int generation) async {
    try {
      final next = await widget.run(
        _tool,
        text: _input.text,
        key: _secret.text,
        operation: _mode,
      );
      if (!mounted || generation != _generation) return;
      setState(() => _results = next);
    } on Object {
      // Decoder exceptions can contain the original token or private input.
      if (!mounted || generation != _generation) return;
      setState(() => _invalid = true);
    }
  }

  void _refresh({bool delay = false}) {
    final generation = ++_generation;
    _cancelPaste();
    _debounce.cancel();
    setState(() {
      _results = const {};
      _invalid = false;
      _pasteFailed = false;
    });
    if (delay) {
      _debounce.run(() => unawaited(_convert(generation)));
    } else {
      unawaited(_convert(generation));
    }
  }

  ToolOperation _initialMode(DeveloperTool tool) {
    if (widget.selection != null &&
        tool.operations.contains(ToolOperation.decode)) {
      return ToolOperation.decode;
    }
    return tool.operations.first;
  }

  void _choose(DeveloperTool? tool) {
    if (tool == null || tool == _tool) return;
    if (widget.selection == null) _input.clear();
    _secret.clear();
    _tool = tool;
    _mode = _initialMode(tool);
    _refresh();
  }

  Future<void> _paste() async {
    // A new paste supersedes an older read, even if the newer read fails.
    // Leave the current conversion running until we have replacement text.
    final route = ModalRoute.of(context);
    if (route?.isCurrent == false) return;
    final revision = ++_pasteRevision;
    if (_pasteFailed) setState(() => _pasteFailed = false);
    bool current() =>
        mounted && revision == _pasteRevision && route?.isCurrent != false;

    final String? text;
    try {
      text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    } on Object {
      if (current()) setState(() => _pasteFailed = true);
      return;
    }
    if (!current() || text == null || text.isEmpty) return;
    _input.text = text;
    _refresh();
  }

  String _modeLabel(ToolOperation mode, AppLocalizations s) => switch (mode) {
    ToolOperation.encode => s.toolEncode,
    ToolOperation.decode => s.toolDecode,
    ToolOperation.format => s.toolFormat,
    ToolOperation.minify => s.toolMinify,
    ToolOperation.escape => s.toolQuote,
    ToolOperation.unescape => s.toolUnquote,
    ToolOperation.convert => s.result,
  };

  String _resultLabel(ToolOutput output, AppLocalizations s) =>
      switch (output) {
        ToolOutput.result => s.result,
        ToolOutput.header => s.toolHeader,
        ToolOutput.payload => s.toolPayload,
        ToolOutput.expires => s.toolExpires,
        ToolOutput.expired => s.toolExpired,
        ToolOutput.utc => 'UTC',
        ToolOutput.local => s.toolLocalTime,
        ToolOutput.seconds => s.toolSeconds,
        ToolOutput.milliseconds => s.toolMillis,
        ToolOutput.sha1 => 'SHA-1',
        ToolOutput.sha256 => 'SHA-256',
        ToolOutput.sha512 => 'SHA-512',
        ToolOutput.md5 => 'MD5',
      };

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final s = context.l10n;
    final gap = SizedBox(height: layout.controlSpacing);
    final code = TextStyle(
      fontFamily: context.appTypography.codeFontFamily,
      fontSize: layout.fontSizeCode,
    );
    final content = SizedBox(
      width: layout.settingsDialogWidth,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButton<DeveloperTool>(
              key: const ValueKey('toolbox_picker'),
              isExpanded: true,
              value: _tool,
              items: [
                for (final item in DeveloperTool.values)
                  DropdownMenuItem(
                    value: item,
                    child: Row(
                      children: [
                        Icon(item.icon, size: layout.iconSize),
                        SizedBox(width: layout.inputPadding),
                        Expanded(
                          child: Text(
                            item.label(s),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
              onChanged: _choose,
            ),
            gap,
            if (_tool.operations.length > 1) ...[
              Wrap(
                spacing: layout.tabSpacing,
                runSpacing: layout.tabSpacing,
                children: [
                  for (final mode in _tool.operations)
                    ChoiceChip(
                      key: ValueKey('toolbox_${mode.name}'),
                      label: Text(_modeLabel(mode, s)),
                      selected: mode == _mode,
                      onSelected: (_) {
                        _mode = mode;
                        _refresh();
                      },
                    ),
                ],
              ),
              gap,
            ],
            if (_tool == DeveloperTool.uuid)
              FilledButton.icon(
                key: const ValueKey('toolbox_generate'),
                onPressed: _refresh,
                icon: const Icon(Icons.refresh),
                label: Text(s.toolGenerate),
              )
            else ...[
              if (_tool == DeveloperTool.hmac) ...[
                TextField(
                  controller: _secret,
                  obscureText: true,
                  enableSuggestions: false,
                  autocorrect: false,
                  decoration: InputDecoration(labelText: s.toolKey),
                  onChanged: (_) => _refresh(delay: true),
                ),
                gap,
              ],
              if (_tool == DeveloperTool.jwt ||
                  _tool == DeveloperTool.timestamp) ...[
                Text(
                  _tool == DeveloperTool.jwt ? s.toolJwtHint : s.toolTimeHint,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                gap,
              ],
              Row(
                children: [
                  Expanded(
                    child: Text(
                      s.toolInput,
                      style: TextStyle(
                        fontWeight: context.appTypography.titleWeight,
                      ),
                    ),
                  ),
                  if (_tool == DeveloperTool.timestamp)
                    TextButton(
                      onPressed: () {
                        _input.text = DateTime.now().millisecondsSinceEpoch
                            .toString();
                        _refresh();
                      },
                      child: Text(s.toolNow),
                    ),
                  TextFieldTapRegion(
                    child: IconButton(
                      onPressed: () => unawaited(_paste()),
                      icon: const Icon(Icons.content_paste),
                      tooltip: s.paste,
                    ),
                  ),
                  IconButton(
                    onPressed: () {
                      _input.clear();
                      _secret.clear();
                      _refresh();
                    },
                    icon: const Icon(Icons.clear),
                    tooltip: s.clear,
                  ),
                ],
              ),
              if (_pasteFailed)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    s.pasteFailed,
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: Theme.of(context).colorScheme.error),
                  ),
                ),
              SizedBox(height: layout.tabSpacing),
              TextField(
                key: const ValueKey('toolbox_input'),
                style: code,
                controller: _input,
                minLines: _tool == DeveloperTool.timestamp ? 1 : 3,
                maxLines: 6,
                autocorrect: false,
                enableSuggestions: false,
                smartDashesType: SmartDashesType.disabled,
                smartQuotesType: SmartQuotesType.disabled,
                onChanged: (_) => _refresh(delay: true),
                decoration: InputDecoration(
                  errorText: _invalid ? s.toolInvalid : null,
                  errorMaxLines: 2,
                ),
              ),
            ],
            for (final entry in _results.entries) ...[
              gap,
              _result(context, entry.key, entry.value, code),
            ],
            SizedBox(height: layout.sectionSpacing),
            Text(s.toolLocal, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    );
    final heading = DialogHeading(Icons.handyman_outlined, s.developerToolbox);
    final anchor = widget.anchor;
    final size = MediaQuery.sizeOf(context);
    if (anchor != null && size.width > layout.settingsDialogWidth) {
      return Dialog(
        alignment: Alignment(
          (anchor.dx / size.width * 2 - 1).clamp(-1, 1),
          (anchor.dy / size.height * 2 - 1).clamp(-1, 1),
        ),
        child: Padding(
          padding: EdgeInsets.all(layout.pagePadding),
          child: SizedBox(
            width: layout.settingsDialogWidth,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: layout.tabSpacing,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: DefaultTextStyle.merge(
                        style: Theme.of(context).textTheme.titleMedium,
                        child: heading,
                      ),
                    ),
                    const CloseButton(),
                  ],
                ),
                Flexible(child: content),
              ],
            ),
          ),
        ),
      );
    }
    return ResponsiveDialogScaffold(
      title: heading,
      content: content,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(s.close),
        ),
      ],
    );
  }

  Widget _result(
    BuildContext context,
    ToolOutput output,
    String value,
    TextStyle code,
  ) {
    final layout = context.appLayout;
    final s = context.l10n;
    final colors = Theme.of(context).colorScheme;
    const limit = 4096;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(context.appShape.panelRadius),
      ),
      child: Padding(
        padding: EdgeInsets.all(layout.inputPadding),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _resultLabel(output, s),
                    style: TextStyle(
                      fontWeight: context.appTypography.titleWeight,
                      color: output == ToolOutput.expired
                          ? colors.error
                          : colors.onSurface,
                    ),
                  ),
                ),
                if (_tool.operations.length == 2)
                  IconButton(
                    tooltip: s.toolSwap,
                    icon: const Icon(Icons.swap_vert),
                    onPressed: () {
                      _input.text = value;
                      _mode = _tool.operations.firstWhere((m) => m != _mode);
                      _refresh();
                    },
                  ),
                CopyFeedback(
                  source: value,
                  builder: (copy, status) => IconButton(
                    key: ValueKey('toolbox_copy_${output.name}'),
                    tooltip: s.copy,
                    icon: Icon(status ?? Icons.copy_outlined),
                    onPressed: () => copy(value, s.valueCopied),
                  ),
                ),
              ],
            ),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: layout.toolboxPreviewHeight,
              ),
              child: SingleChildScrollView(
                primary: false,
                child: SelectableText(
                  value.length > limit ? value.substring(0, limit) : value,
                  key: ValueKey('toolbox_result_${output.name}'),
                  style: code,
                ),
              ),
            ),
            if (value.length > limit)
              Text(
                s.toolTruncated,
                style: Theme.of(context).textTheme.bodySmall,
              ),
          ],
        ),
      ),
    );
  }
}
