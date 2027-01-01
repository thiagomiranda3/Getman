// Re-Editor 0.10.0 (MIT, Reqable). See GETMAN.md for local changes.
part of 're_editor.dart';

final kIsMacOS = defaultTargetPlatform == TargetPlatform.macOS;
// Evaluate per use so a mobile platform override cannot leak to other tests.
bool get kIsAndroid => defaultTargetPlatform == TargetPlatform.android;
bool get kIsIOS => defaultTargetPlatform == TargetPlatform.iOS;
