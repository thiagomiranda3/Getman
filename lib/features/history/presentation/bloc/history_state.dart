// Keep the most recent usable list even if the history stream is interrupted.
import 'package:collection/collection.dart';
import 'package:equatable/equatable.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';

class HistoryState extends Equatable {
  const new({
    this.history = const [],
    this.isLoading = false,
    this.watchFailed = false,
    this.writeUnconfirmed = false,
  });
  final List<HttpRequestConfigEntity> history;

  /// A row selected from an earlier search may have been removed or
  /// replaced by a later send while the menu was open.
  HttpRequestConfigEntity? entryById(String id) =>
      history.firstWhereOrNull((entry) => entry.id == id);

  final bool isLoading;
  final bool watchFailed;
  final bool writeUnconfirmed;

  @override
  List<Object?> get props => [
    history,
    isLoading,
    watchFailed,
    writeUnconfirmed,
  ];

  HistoryState copyWith({
    List<HttpRequestConfigEntity>? history,
    bool? isLoading,
    bool? watchFailed,
    bool? writeUnconfirmed,
  }) => HistoryState(
    history: history ?? this.history,
    isLoading: isLoading ?? this.isLoading,
    watchFailed: watchFailed ?? this.watchFailed,
    writeUnconfirmed: writeUnconfirmed ?? this.writeUnconfirmed,
  );
}
