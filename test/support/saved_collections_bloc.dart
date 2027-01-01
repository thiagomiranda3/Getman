// Read-only collection fixtures for widget tests. All supplied requests have
// already been saved. Persistence and close tests use the real CollectionsBloc
// or a controlled fake with an explicit pending write.
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_bloc.dart';
import 'package:getman/features/collections/presentation/bloc/collections_event.dart';
import 'package:getman/features/collections/presentation/bloc/collections_state.dart';

class SavedCollectionsBloc extends Bloc<CollectionsEvent, CollectionsState>
    implements CollectionsBloc {
  new([CollectionsState? state]) : super(state ?? CollectionsState());

  @override
  Set<String> get unconfirmedRequestIds => const {};

  @override
  Future<bool> confirmRequestSaves(Set<String> ids) async => true;

  @override
  Future<void> waitForPendingEdits() async {}

  @override
  Future<void> flushPendingSaves() async {}
}
