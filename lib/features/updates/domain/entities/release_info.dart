// Update-feature domain entities: the target UpdatePlatform enum and the
// ReleaseInfo the updater consumes; see class docs below.

import 'package:equatable/equatable.dart';

/// The desktop platforms Getman ships update artifacts for.
enum UpdatePlatform { macosArm64, macosX64, windows, linux }

/// A single GitHub release reduced to what the updater needs: the semantic
/// [version] (no leading `v`), the release [changelog] body, and the
/// platform-specific [assetUrl] to download (null if no matching asset).
class ReleaseInfo extends Equatable {
  const new({
    required this.version,
    required this.changelog,
    required this.assetUrl,
    this.mandatory = false,
  });

  final String version;
  final String? changelog;
  final String? assetUrl;
  final bool mandatory;

  @override
  List<Object?> get props => [version, changelog, assetUrl, mandatory];
}
