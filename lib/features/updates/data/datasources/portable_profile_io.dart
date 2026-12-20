// The external supervisor selects a local, isolated Hive profile. A portable
// binary launched without its supervisor must never open the installed profile.
import 'dart:io';

import 'package:path/path.dart' as p;

String portableProfile() {
  if (!Platform.isLinux && !Platform.isWindows) {
    throw UnsupportedError('Portable Getman requires Linux or Windows');
  }
  return resolvePortableProfile(
    File(Platform.resolvedExecutable),
    Platform.environment,
  );
}

String resolvePortableProfile(File executable, Map<String, String> env) {
  final profile = env['UPDATE_PROFILE'] ?? '';
  final ticket = env['UPDATE_TRIAL'] ?? '';
  final versions = executable.parent.parent;
  final data = p.join(versions.parent.path, 'data');
  if (!RegExp(r'^[A-Za-z0-9_-]{32}$').hasMatch(ticket) ||
      p.basename(versions.path) != 'versions' ||
      !p.isAbsolute(profile) ||
      p.normalize(profile) != profile ||
      !p.equals(p.dirname(profile), data) ||
      !RegExp(r'^(original|trial-[a-zA-Z0-9_-]+)$')
          .hasMatch(p.basename(profile))) {
    throw const FormatException('Start Getman from GetmanLauncher');
  }
  for (final path in [versions.path, executable.parent.path, data, profile]) {
    if (FileSystemEntity.typeSync(path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const FormatException('Missing or linked portable directory');
    }
  }
  return profile;
}
