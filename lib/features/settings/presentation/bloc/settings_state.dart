// Settings remain usable in memory if their latest write fails.

import 'package:equatable/equatable.dart';
import 'package:getman/features/settings/domain/entities/settings_entity.dart';

class SettingsState extends Equatable {
  const new({
    required this.settings,
    this.saveFailed = false,
    this.workspaceAccessFailed = false,
    this.workspaceChangePending = false,
  });

  factory initial() => const SettingsState(settings: SettingsEntity());
  final SettingsEntity settings;
  final bool saveFailed;

  // A failed startup grant applies only to this session. The saved bookmark
  // remains available on the next launch after remounting a drive.
  final bool workspaceAccessFailed;

  // A restart can still recover the previous connection until the new
  // location (or disconnection) reaches preferences.
  final bool workspaceChangePending;

  // A different grant can point elsewhere even at the same address.
  bool replacesWorkspace(String? path, String? bookmark) =>
      settings.workspacePath != null &&
      (workspaceAccessFailed ||
          settings.workspacePath != path ||
          settings.workspaceBookmark != bookmark);

  /// A readable directory at the old path can be a different workspace.
  /// Keep the saved location for Settings, not for file or Git operations.
  String? get activeWorkspacePath =>
      workspaceAccessFailed ? null : settings.workspacePath;

  @override
  List<Object?> get props => [
    settings,
    saveFailed,
    workspaceAccessFailed,
    workspaceChangePending,
  ];

  SettingsState copyWith({
    SettingsEntity? settings,
    bool? saveFailed,
    bool? workspaceAccessFailed,
    bool? workspaceChangePending,
  }) {
    return SettingsState(
      settings: settings ?? this.settings,
      saveFailed: saveFailed ?? this.saveFailed,
      workspaceAccessFailed:
          workspaceAccessFailed ?? this.workspaceAccessFailed,
      workspaceChangePending:
          workspaceChangePending ?? this.workspaceChangePending,
    );
  }
}
