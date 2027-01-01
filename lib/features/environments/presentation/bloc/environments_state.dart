// Keep the last usable environments on a read failure. A failed write is
// independent of the read status and remains editable until acknowledged.

import 'package:equatable/equatable.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';

class EnvironmentsState extends Equatable {
  const new({
    this.environments = const [],
    this.isLoading = false,
    this.loadFailed = false,
    this.saveFailed = false,
  });
  final List<EnvironmentEntity> environments;
  final bool isLoading;
  final bool loadFailed;
  final bool saveFailed;

  @override
  List<Object?> get props => [environments, isLoading, loadFailed, saveFailed];

  EnvironmentsState copyWith({
    List<EnvironmentEntity>? environments,
    bool? isLoading,
    bool? loadFailed,
    bool? saveFailed,
  }) {
    return EnvironmentsState(
      environments: environments ?? this.environments,
      isLoading: isLoading ?? this.isLoading,
      loadFailed: loadFailed ?? this.loadFailed,
      saveFailed: saveFailed ?? this.saveFailed,
    );
  }
}
