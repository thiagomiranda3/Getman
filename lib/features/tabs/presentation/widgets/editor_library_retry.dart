// Keep recovery reachable within an open snippet or tab-group dialog.
// A failed read blocks only these editors. A failed write keeps drafts live.
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/tabs/presentation/bloc/editor_library_cubit.dart';
import 'package:getman/l10n/l10n.dart';

class EditorLibraryRetry extends StatefulWidget {
  const new(this.library, {super.key});
  final EditorLibraryCubit library;

  @override
  State<EditorLibraryRetry> createState() => _EditorLibraryRetryState();
}

class _EditorLibraryRetryState extends State<EditorLibraryRetry> {
  bool _busy = false;

  Future<void> _retry() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final library = widget.library;
      if (library.state.loadFailed) {
        await library.retryLoad();
      } else {
        await library.flushPendingSaves();
      }
    } on PersistenceFailure {
      // Keep the message and the latest draft available for another attempt.
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: context.appLayout.tabSpacing,
      children: [
        Semantics(
          liveRegion: true,
          child: Text(
            widget.library.state.loadFailed
                ? s.editorLibraryRead
                : s.editorLibraryWrite,
          ),
        ),
        TextButton(
          onPressed: _busy ? null : _retry,
          child: Text(s.persistenceRetry),
        ),
      ],
    );
  }
}
