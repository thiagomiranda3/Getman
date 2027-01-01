// Settings remain usable in memory if their latest write fails.

import 'package:equatable/equatable.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';

class SettingsState extends Equatable {
  const new({required this.settings, this.saveFailed = false});

  factory initial() => const SettingsState(settings: SettingsEntity());
  final SettingsEntity settings;
  final bool saveFailed;

  @override
  List<Object?> get props => [settings, saveFailed];

  SettingsState copyWith({SettingsEntity? settings, bool? saveFailed}) {
    return SettingsState(
      settings: settings ?? this.settings,
      saveFailed: saveFailed ?? this.saveFailed,
    );
  }
}
