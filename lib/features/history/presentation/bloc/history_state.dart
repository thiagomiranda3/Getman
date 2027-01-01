// Keep the most recent usable list even if the history stream is interrupted.
import 'package:equatable/equatable.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';

class HistoryState extends Equatable {
  const new({
    this.history = const [],
    this.isLoading = false,
    this.watchFailed = false,
  });
  final List<HttpRequestConfigEntity> history;
  final bool isLoading;
  final bool watchFailed;

  @override
  List<Object?> get props => [history, isLoading, watchFailed];

  HistoryState copyWith({
    List<HttpRequestConfigEntity>? history,
    bool? isLoading,
    bool? watchFailed,
  }) => HistoryState(
    history: history ?? this.history,
    isLoading: isLoading ?? this.isLoading,
    watchFailed: watchFailed ?? this.watchFailed,
  );
}
