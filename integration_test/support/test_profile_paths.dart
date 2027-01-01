// Redirect path_provider calls made outside the injected storage layer.
// Media playback and HTML previews must only touch the test's own files.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _ProfilePaths extends PathProviderPlatform {
  new(this.root);

  final Directory root;

  @override
  Future<String> getTemporaryPath() async => root.path;

  @override
  Future<String> getApplicationSupportPath() async => root.path;

  @override
  Future<String> getApplicationCachePath() async => root.path;

  @override
  Future<String> getApplicationDocumentsPath() async => root.path;
}

/// Keep the override installed through app disposal. Each test restores
/// its predecessor so it can also run inside another isolated harness.
void useTestProfilePaths(Directory profile) {
  final previous = PathProviderPlatform.instance;
  PathProviderPlatform.instance = _ProfilePaths(profile);
  addTearDown(() => PathProviderPlatform.instance = previous);
}
