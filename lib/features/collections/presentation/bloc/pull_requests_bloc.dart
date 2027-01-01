// PullRequestsBloc: loads gh availability + open PRs and drives PR creation
// over PullRequestService. Droppable while busy (_dropWhileBusy) since a
// concurrent gh call could race the push/create. defaultBase is cached per
// workspace root. A form receives only its own creation result, including
// a skipped attempt while another operation is in flight.
import 'dart:async';
import 'dart:developer';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/features/collections/domain/entities/pull_request.dart';
import 'package:getman/features/collections/domain/pull_request_service.dart';
import 'package:getman/features/collections/presentation/bloc/pull_requests_event.dart';
import 'package:getman/features/collections/presentation/bloc/pull_requests_state.dart';

class PullRequestsBloc extends Bloc<PullRequestsEvent, PullRequestsState> {
  new({required this._service}) : super(const PullRequestsState()) {
    on<LoadPullRequests>(_onLoad);
    on<CreatePullRequest>(_onCreate);
  }

  final PullRequestService _service;

  Completer<PrCreationResult?>? _pending;

  void _finish([PrCreationResult? result]) {
    _pending?.complete(result);
    _pending = null;
  }

  @override
  Future<void> close() {
    _finish();
    return super.close();
  }

  PullRequestsState _forRoot(String root) =>
      state.root == root ? state : PullRequestsState(root: root);

  Future<void> _onLoad(
    LoadPullRequests event,
    Emitter<PullRequestsState> emit,
  ) async {
    if (_dropWhileBusy('LoadPullRequests')) return;
    emit(_forRoot(event.root).copyWith(status: PrStatus.loading));
    try {
      final availability = await _service.availability(event.root);
      if (availability != GhAvailability.available) {
        emit(
          state.copyWith(
            status: PrStatus.ready,
            availability: availability,
            prs: const [],
          ),
        );
        return;
      }
      final prs = await _service.list(event.root);
      final base = state.defaultBase ?? await _service.defaultBase(event.root);
      emit(
        state.copyWith(
          status: PrStatus.ready,
          availability: availability,
          prs: prs,
          defaultBase: base,
        ),
      );
    } on Object catch (e) {
      _fail(emit, e);
    }
  }

  Future<void> _onCreate(
    CreatePullRequest event,
    Emitter<PullRequestsState> emit,
  ) async {
    final reply = event.completion;
    if (reply != null && (reply.isCompleted || reply == _pending)) return;
    if (isClosed ||
        _dropWhileBusy('CreatePullRequest') ||
        (reply != null && !state.belongsTo(event.root))) {
      reply?.complete(null);
      return;
    }
    _pending = reply;
    try {
      if (event.canStart?.call() == false) return;
      emit(_forRoot(event.root).copyWith(status: PrStatus.creating));
      final ref = await _service.create(
        event.root,
        base: event.base,
        title: event.title,
        body: event.body,
        draft: event.draft,
      );
      if (isClosed || emit.isDone) return;
      _finish((created: ref, errorMessage: null));
      final prs = await _listAfterCreation(event.root);
      if (isClosed || emit.isDone) return;
      emit(
        state.copyWith(
          status: PrStatus.ready,
          prs: prs,
          lastCreated: ref,
          formResult: reply != null,
        ),
      );
    } on Object catch (e) {
      if (isClosed || emit.isDone) return;
      _fail(emit, e);
      _finish((created: null, errorMessage: state.errorMessage));
    } finally {
      // Covers a rejected guard. close() may also have released the form.
      _finish();
    }
  }

  // The PR exists. A transient list error must not invite a second creation.
  Future<List<PullRequestEntity>> _listAfterCreation(String root) async {
    try {
      return await _service.list(root);
    } on Object catch (e) {
      log('created PR but list refresh failed: $e', name: 'PullRequestsBloc');
      return state.prs;
    }
  }

  /// Drops a second op while one is running: a concurrent gh call could race
  /// the push/create. A form gets a skipped result instead of waiting.
  bool _dropWhileBusy(String event) {
    if (state.isBusy) {
      log('dropping $event while busy', name: 'PullRequestsBloc');
      return true;
    }
    return false;
  }

  void _fail(Emitter<PullRequestsState> emit, Object error) {
    log('pull-request op failed: $error', name: 'PullRequestsBloc');
    emit(
      state.copyWith(
        status: PrStatus.error,
        errorMessage: error.toString(),
        formResult: _pending != null,
      ),
    );
  }
}
