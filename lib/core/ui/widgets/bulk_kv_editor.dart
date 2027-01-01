// Multiline "Key: Value" bulk-edit text view backing the bulk mode of the
// params/headers tabs; mirrors KeyValueListEditor's echo-suppression so the
// BLoC round-trip never resets the field mid-type.
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/developer_toolbox/presentation/contextual_toolbox.dart';
import 'package:getman/l10n/l10n.dart';

/// The last raw input for this request and section, held only while away.
final class BulkKvDraft {
  ({String source, TextEditingValue value})? _saved;
}

/// A single multiline `key: value` text view backing the bulk-edit mode of the
/// params and headers tabs. Format-agnostic: it reports the **raw text** up via
/// [onChanged]; the owning tab view parses it with `BulkKvCodec` and runs its
/// existing `encode` closure, so bulk and row modes produce identical canonical
/// values.
///
/// Echoes keep the live editing value. An external insertion (e.g. Undo after
/// switching from rows) adds one line without reformatting unfinished drafts.
class BulkKvEditor extends StatefulWidget {
  const new({
    required this.initialText,
    required this.onChanged,
    super.key,
    this.canonicalize,
    this.draft,
    this.fieldPrefix,
  });

  /// The serialized canonical value at open time (and on every external
  /// change).
  final String initialText;
  final BulkKvDraft? draft;

  /// Reports the raw text upward on every keystroke.
  final ValueChanged<String> onChanged;

  /// How the owner canonicalizes raw text before echoing it back as
  /// [initialText] (e.g. `BulkKvCodec.serialize(parse(raw))`). Needed for
  /// echo suppression: the echo of an in-progress edit rarely equals the raw
  /// keystrokes (`X` comes back as `X: `), so an exact-text check alone
  /// re-seeds the field mid-type. Null keeps the exact-text check only.
  final String Function(String raw)? canonicalize;

  /// When set, the field gets a stable `ValueKey('<prefix>_bulk')` so E2E tests
  /// can target it (mirrors `KeyValueListEditor.fieldPrefix`).
  final String? fieldPrefix;

  @override
  State<BulkKvEditor> createState() => _BulkKvEditorState();
}

class _BulkKvEditorState extends State<BulkKvEditor> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    final saved = widget.draft?._saved;
    widget.draft?._saved = null;
    _controller = saved != null && _matches(saved.value.text, saved.source)
        ? TextEditingController.fromValue(
            saved.value.copyWith(composing: TextRange.empty),
          )
        : TextEditingController(text: widget.initialText);
  }

  bool _matches(String raw, String source) {
    final next = widget.initialText;
    if (raw == next) return true;
    final normalize = widget.canonicalize;
    if (normalize == null) return false;
    // A final keystroke may have reached the model after deactivation.
    // If the source is unchanged, also allow spaces that the parser trims.
    final projection = normalize(raw);
    return projection == next ||
        source == next && projection == normalize(next);
  }

  @override
  void deactivate() {
    final value = _controller.value;
    widget.draft?._saved =
        value.text == widget.initialText && !value.selection.isValid
        ? null
        : (source: widget.initialText, value: value);
    super.deactivate();
  }

  @override
  void didUpdateWidget(BulkKvEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.initialText;
    if (next == oldWidget.initialText || next == _controller.text) return;
    final canonicalize = widget.canonicalize;
    if (canonicalize != null && widget.fieldPrefix == oldWidget.fieldPrefix) {
      // A row can already contain spaces that the bulk parser trims. Use
      // the original spelling until the first keystroke. The latest edit
      // may not have had a frame of its own.
      final current = _controller.text == oldWidget.initialText
          ? _controller.text
          : canonicalize(_controller.text);
      if (next == current) return;
      final inserted = _insertedRow(current, next, canonicalize);
      if (inserted != null) {
        _controller.value = inserted;
        return;
      }
    }
    _controller.text = next;
  }

  TextEditingValue? _insertedRow(
    String current,
    String next,
    String Function(String) canonicalize,
  ) {
    final before = current.isEmpty ? const <String>[] : current.split('\n');
    final after = next.split('\n');
    if (after.length != before.length + 1) return null;
    var index = 0;
    while (index < before.length && before[index] == after[index]) {
      index++;
    }
    for (var i = index; i < before.length; i++) {
      if (before[i] != after[i + 1]) return null;
    }
    final row = after[index];
    if (canonicalize(row).isEmpty) return null;

    // Locate the gap after the preceding *named* line. A blank line, a bare
    // disable marker or a value without a key belongs to the user's draft.
    final value = _controller.value;
    final raw = value.text;
    final newline = raw.contains('\r\n') ? '\r\n' : '\n';
    final literal = current == raw;
    var offset = 0;
    while (index > 0) {
      final end = raw.indexOf('\n', offset);
      if (end < 0) {
        // Appending after an unfinished line leaves its caret and IME alone.
        return value.copyWith(text: '$raw$newline$row');
      }
      if (literal || canonicalize(raw.substring(offset, end)).isNotEmpty) {
        index--;
      }
      offset = end + 1;
    }
    // TextEditingValue.replaced drops direction and expands a selection
    // ending at the gap. Only move endpoints belonging to the next line.
    final inserted = raw.isEmpty ? row : '$row$newline';
    int shift(int point, TextRange range) =>
        point > offset || (point == offset && range.start == offset)
        ? point + inserted.length
        : point;
    final selection = value.selection;
    final composing = value.composing;
    return value.copyWith(
      text: raw.replaceRange(offset, offset, inserted),
      selection: selection.copyWith(
        baseOffset: shift(selection.baseOffset, selection),
        extentOffset: shift(selection.extentOffset, selection),
      ),
      composing: TextRange(
        start: shift(composing.start, composing),
        end: shift(composing.end, composing),
      ),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final typography = context.appTypography;
    final theme = Theme.of(context);

    final textStyle = TextStyle(
      fontFamily: typography.codeFontFamily,
      fontSize: layout.fontSizeCode,
      fontWeight: typography.bodyWeight,
      color: theme.colorScheme.onSurface,
    );

    return TextField(
      contextMenuBuilder: toolboxTextMenu,
      key: widget.fieldPrefix == null
          ? null
          : ValueKey('${widget.fieldPrefix}_bulk'),
      controller: _controller,
      onChanged: widget.onChanged,
      maxLines: null,
      expands: true,
      keyboardType: TextInputType.multiline,
      textAlignVertical: TextAlignVertical.top,
      autocorrect: false,
      enableSuggestions: false,
      style: textStyle,
      decoration: InputDecoration(
        hintText: context.l10n.bulkHint,
        hintMaxLines: 2,
        alignLabelWithHint: true,
        contentPadding: EdgeInsets.all(layout.inputPadding),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(context.appShape.inputRadius),
        ),
      ),
    );
  }
}
