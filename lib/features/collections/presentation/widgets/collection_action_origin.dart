// A row press, menu or dialog belongs to the workspace where it started.
// Keep the opening token and settings path, never a widget or tree snapshot.
import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/settings/presentation/bloc/settings_bloc.dart';

class CollectionActionOrigin {
  factory of(BuildContext context) =>
      CollectionActionOrigin.capture(context, context.read<CollectionsBloc>());

  new capture(BuildContext context, this.bloc)
    : _opening = bloc.state.workspaceOpening,
      _settings = context.read<SettingsBloc?>() {
    _path = _settings?.state.settings.workspacePath;
  }

  final CollectionsBloc bloc;
  final Object _opening;
  final SettingsBloc? _settings;
  late final String? _path;

  // Settings can publish a new path before the workspace listener has
  // delivered its change to CollectionsBloc. Check both in event order.
  bool current() =>
      !bloc.isClosed &&
      identical(bloc.state.workspaceOpening, _opening) &&
      _settings?.state.settings.workspacePath == _path;

  /// Keep the prompt open with its draft when the queued edit cannot apply.
  Future<String?> confirm(
    String conflict,
    CollectionDialogEdit Function(
      bool Function() current,
      Completer<bool> accepted,
    )
    edit,
  ) async {
    if (!current()) return conflict;
    final accepted = Completer<bool>();
    bloc.add(edit(current, accepted));
    return await accepted.future && current() ? null : conflict;
  }
}
