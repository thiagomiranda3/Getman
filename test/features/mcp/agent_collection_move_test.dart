// Desktop commands must report the tree's decision if a queued reload
// invalidates a move after initial validation. Uses no server or local files.
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/collections/domain/entities/collection_node_entity.dart';
import 'package:getman/features/collections/domain/repositories/collections_repository.dart';
import 'package:getman/features/collections/domain/usecases/collections_usecases.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/mcp/domain/agent_commands.dart';
import 'package:getman/features/mcp/presentation/widgets/agent_desktop.dart';
import 'package:getman/features/mcp/presentation/widgets/agent_window.dart';
import 'package:mocktail/mocktail.dart';

class _Repository extends Mock implements CollectionsRepository;

void main() {
  const item = CollectionNodeEntity(id: 'item', name: 'Inner');
  const folder = CollectionNodeEntity(id: 'A', name: 'A', children: [item]);
  const destination = CollectionNodeEntity(id: 'B', name: 'B');

  testWidgets('move only reports success if the current tree accepts it', (
    tester,
  ) async {
    final repository = _Repository();
    registerFallbackValue(<CollectionNodeEntity>[]);
    when(() => repository.saveCollections(any())).thenAnswer((_) async {});
    final bloc = CollectionsBloc(
      getCollectionsUseCase: GetCollectionsUseCase(repository),
      saveCollectionsUseCase: SaveCollectionsUseCase(repository),
    );
    addTearDown(bloc.close);
    await tester.pumpWidget(
      BlocProvider.value(
        value: bloc,
        child: SizedBox(key: agentShellKey),
      ),
    );
    Future<Map<String, Object?>> move() => executeDesktopCommand(
      AgentCommand.node,
      {'action': 'move', 'node': 'item', 'parent': 'B'},
      () => true,
    );

    bloc.add(const ReplaceCollections([folder, destination]));
    await tester.pump();
    bloc.add(const ReplaceCollections([folder]));
    final rejected = move();
    await tester.pump(Duration.zero);
    expect(bloc.state.collections, [folder]);
    expect(await rejected, contains('error'));

    bloc.add(const ReplaceCollections([folder, destination]));
    await tester.pump();
    final accepted = move();
    await tester.pump(Duration.zero);
    expect(await accepted, {'ok': true});
    expect(bloc.state.collections.last.children, [item]);
    await bloc.flushPendingSaves();
  });
}
