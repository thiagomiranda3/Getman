// Reactive folder defaults for a linked tab. Disconnected editors use an
// empty chain. Recompute only on tree or tab linkage changes.
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/domain/entities/folder_chain.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/domain/logic/collections_tree_helper.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';

FolderChain watchTabFolders(BuildContext context, String tabId) {
  final nodeId = context.select<TabsBloc, String?>(
    (b) => b.state.tabs.byId(tabId)?.variableNodeId,
  );
  context.select<CollectionsBloc?, Record>((b) => (b?.state.collections,));
  return CollectionsTreeHelper.folderChain(
    context.read<CollectionsBloc?>()?.state.collections ?? const [],
    nodeId,
  );
}
