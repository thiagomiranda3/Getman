// Keep clipboard confirmation on the source control. Read the text lazily
// so rebuilding a toolbar never serializes a response. Only actions in a
// dismissed menu need a global confirmation.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/l10n/l10n.dart';

enum _CopyResult { copied, reportedFailure, localFailure }

/// Copy a value without including its contents in an error message.
Future<bool> copyAppText(
  BuildContext context,
  String text, {
  String? confirmation,
}) async =>
    await _writeText(context, text, confirmation: confirmation) ==
    _CopyResult.copied;

Future<_CopyResult> _writeText(
  BuildContext context,
  String text, {
  String? confirmation,
}) async {
  // Dialog controls may live outside the workspace Scaffold. They keep
  // their own status icon and accessible error in that case.
  final messenger = Scaffold.maybeOf(context) == null
      ? null
      : ScaffoldMessenger.of(context);
  final failure = context.l10n.copyFailed;
  try {
    await Clipboard.setData(ClipboardData(text: text));
  } on Object {
    if (messenger == null || !messenger.mounted) {
      return _CopyResult.localFailure;
    }
    showAppSnackBarVia(messenger, failure);
    return _CopyResult.reportedFailure;
  }
  if (messenger != null && confirmation != null) {
    showAppSnackBarVia(messenger, confirmation, routine: true);
  }
  return _CopyResult.copied;
}

typedef CopyText = void Function(String text, String confirmation);

/// The builder keeps the same button and hit target. Swap its icon while
/// the live region announces the localized result. Change [source] when a
/// row is recycled or the displayed response changes.
class CopyFeedback extends StatefulWidget {
  const new({required this.source, required this.builder, super.key});

  final Object? source;
  final Widget Function(CopyText copy, IconData? status) builder;

  @override
  State<CopyFeedback> createState() => _CopyFeedbackState();
}

class _CopyFeedbackState extends State<CopyFeedback> {
  Timer? _timer;
  int _generation = 0;
  IconData? _status;
  String? _message;

  @override
  void didUpdateWidget(CopyFeedback oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.source, oldWidget.source)) {
      _generation++;
      _clear();
    }
  }

  void _clear() {
    _timer?.cancel();
    _status = null;
    _message = null;
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _copy(String text, String confirmation) async {
    final generation = ++_generation;
    final result = await _writeText(context, text);
    if (!mounted || generation != _generation) return;
    setState(() {
      _status = result == _CopyResult.copied
          ? Icons.check
          : Icons.error_outline;
      // A snackbar already has a live region. Keep the visual error icon
      // in both layouts, but announce locally only without a snackbar.
      _message = switch (result) {
        _CopyResult.copied => confirmation,
        _CopyResult.localFailure => context.l10n.copyFailed,
        _CopyResult.reportedFailure => null,
      };
    });
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 1500), () => setState(_clear));
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: _message != null,
      label: _message,
      child: widget.builder(
        (text, confirmation) => unawaited(_copy(text, confirmation)),
        _status,
      ),
    );
  }
}
