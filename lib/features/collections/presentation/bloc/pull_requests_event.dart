// PullRequestsBloc events: LoadPullRequests (checks gh availability, then
// lists open PRs) and CreatePullRequest (pushes the branch and opens a PR).
import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:getman/features/collections/domain/entities/pull_request.dart';

abstract class PullRequestsEvent extends Equatable {
  const new();

  @override
  List<Object?> get props => [];
}

/// Check availability, then (if ready) load open PRs for [root].
class LoadPullRequests extends PullRequestsEvent {
  const new(this.root);
  final String root;

  @override
  List<Object?> get props => [root];
}

/// An acknowledged creation does not wait on the follow-up list refresh.
typedef PrCreationResult = ({PullRequestRef? created, String? errorMessage});

class CreatePullRequest extends PullRequestsEvent {
  const new(
    this.root, {
    required this.base,
    required this.title,
    required this.body,
    required this.draft,
    this.completion,
    this.canStart,
  });

  final String root;
  final String base;
  final String title;
  final String body;
  final bool draft;

  /// Only this attempt's result, or null when skipped or shut down.
  final Completer<PrCreationResult?>? completion;

  /// Recheck the connection and branch between the click and the first push.
  final bool Function()? canStart;

  @override
  List<Object?> get props => [
    root,
    base,
    title,
    body,
    draft,
    completion,
    canStart,
  ];
}
