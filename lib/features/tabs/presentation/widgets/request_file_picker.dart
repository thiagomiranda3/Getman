// Binary and multipart selection belongs to a single visit to an unchanged
// draft. A platform dialog can outlive the editor, a row or the entire tab.
import 'package:file_picker/file_picker.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_state.dart';
import 'package:getman/l10n/l10n.dart';

// A held key or second click should not stack native file dialogs. A different
// draft may supersede the pending one without waiting for its dialog to close.
final _pending = Expando<RequestDraft>();

Future<void> pickRequestFile(
  BuildContext context,
  String tabId, {
  required String pathUnavailable,
  required void Function(String path, String name) onPicked,
  bool Function()? rowAvailable,
}) async {
  final bloc = context.read<TabsBloc>();
  final draft = bloc.state.activeDraft;
  if (draft == null || draft.tabId != tabId || _pending[bloc] == draft) return;
  final route = ModalRoute.of(context);
  _pending[bloc] = draft;
  try {
    PlatformFile? file;
    String? path;
    var failed = false;
    try {
      file = await FilePicker.pickFile();
      if (file == null) return;
      path = file.path;
    } on Object {
      // A platform error may contain a private filename or native stack.
      failed = true;
    }
    if (!context.mounted ||
        route?.isCurrent == false ||
        bloc.isClosed ||
        bloc.state.activeDraft != draft ||
        rowAvailable?.call() == false) {
      return;
    }
    if (failed) {
      showAppSnackBar(context, context.l10n.fileSelectionFailed);
    } else if (path == null || path.isEmpty) {
      showAppSnackBar(context, pathUnavailable);
    } else {
      onPicked(path, file!.name);
    }
  } finally {
    if (_pending[bloc] == draft) _pending[bloc] = null;
  }
}
