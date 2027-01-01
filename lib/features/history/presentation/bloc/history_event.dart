// The history watch starts automatically. Mutations accept an optional
// completion so a caller can offer Undo only after storage acknowledges it.
import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';

abstract class HistoryEvent extends Equatable {
  const new();
  @override
  List<Object?> get props => [];
}

/// Supplied by the repository subscription, newest first.
class HistoryUpdated extends HistoryEvent {
  const new(this.history);
  final List<HttpRequestConfigEntity> history;
  @override
  List<Object?> get props => [history];
}

/// Covers both a failed append and an unconfirmed trim. No request data
/// crosses the boundary. Acknowledging a notice never submits another send.
class HistoryWriteFailed extends HistoryEvent {
  const new();
}

class DismissHistoryNotice extends HistoryEvent {
  const new();
}

class RetryHistory extends HistoryEvent {
  const new();
}

enum HistoryResult { saved, failed, skipped }

sealed class HistoryChange extends HistoryEvent {
  const new({this.completion});
  final Completer<HistoryResult>? completion;

  @override
  List<Object?> get props => [?completion];
}

class DeleteHistoryEntry extends HistoryChange {
  const new(this.id, {super.completion});
  final String id;
  @override
  List<Object?> get props => [id, ...super.props];
}

/// Scope a bulk deletion to the IDs captured when the user confirmed.
class ClearHistory extends HistoryChange {
  const new({this.ids, super.completion});
  final Set<String>? ids;
  @override
  List<Object?> get props => [?ids, ...super.props];
}

/// Undo. The repository skips signatures already re-sent and orders by sentAt.
class RestoreHistoryEntries extends HistoryChange {
  const new(this.entries, {super.completion});
  final List<HttpRequestConfigEntity> entries;
  @override
  List<Object?> get props => [entries, ...super.props];
}
