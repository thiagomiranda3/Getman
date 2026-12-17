// Use cases wrapping SettingsRepository: GetSettingsUseCase and
// SaveSettingsUseCase.

import 'package:getman/features/settings/domain/entities/settings_entity.dart';
import 'package:getman/features/settings/domain/repositories/settings_repository.dart';

class GetSettingsUseCase {
  new(this.repository);
  final SettingsRepository repository;
  Future<SettingsEntity> call() => repository.getSettings();
}

class SaveSettingsUseCase {
  new(this.repository);
  final SettingsRepository repository;
  Future<void> call(SettingsEntity settings) =>
      repository.saveSettings(settings);
}
