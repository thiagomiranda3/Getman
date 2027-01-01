// Smart filters are local to the library. Guard the name and query the
// user reviewed, independently of unrelated changes to the request tree.
import 'dart:async';

import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/app_snack_bar.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/l10n/l10n.dart';

Future<bool> applySmartFilter(
  CollectionsBloc bloc,
  String name, {
  required String? expected,
  required String? query,
  bool Function()? canApply,
}) {
  if (bloc.isClosed) return Future.syncValue(false);
  final accepted = Completer<bool>();
  bloc.add(
    SaveSmartCollection(
      name,
      query,
      expected: (query: expected),
      canApply: canApply,
      accepted: accepted,
    ),
  );
  return accepted.future;
}

Future<bool> deleteSmartCollectionWithUndo(
  BuildContext context,
  CollectionsBloc bloc,
  String name,
  String query, {
  bool Function()? canApply,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final order = reserveAppUndo(messenger);
  final s = context.l10n;
  final removed = await applySmartFilter(
    bloc,
    name,
    expected: query,
    query: null,
    canApply: canApply,
  );
  if (!removed) return false;
  if (!bloc.isClosed && !bloc.state.library.smart.containsKey(name)) {
    showAppSnackBarVia(
      messenger,
      s.deletedNamed(name),
      undoOrder: order,
      actionLabel: s.undo,
      duration: const Duration(seconds: 5),
      onAction: () {
        if (!bloc.isClosed) {
          bloc.add(SaveSmartCollection(name, query, restoring: true));
        }
      },
    );
  }
  return true;
}
