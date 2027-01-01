// Run local search in a native isolate. Do not send the dialog, its
// cancellation callback or any live tab state to the worker.
import 'package:flutter/foundation.dart';
import 'package:getman/features/collections/domain/logic/workspace_search.dart';

Future<List<SearchHit>?> runWorkspaceSearch(
  WorkspaceQuery input, {
  required bool Function() current,
}) async {
  if (!current()) return null;
  final hits = await compute<WorkspaceQuery, List<SearchHit>>(
    searchWorkspace,
    input,
  );
  return current() ? hits : null;
}
