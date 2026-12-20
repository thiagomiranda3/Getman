// Generate only public build inputs. Fail the build on a partial opt-in.
import 'dart:convert';
import 'dart:io';

Map<String, Object> desktopDefines(Map<String, String> env, String platform) {
  if (platform != 'windows' && platform != 'linux') {
    throw ArgumentError.value(platform);
  }
  final flag = env['GETMAN_SIGN_DESKTOP_UPDATES'] ?? '';
  if (flag.isEmpty || flag == 'false') {
    final version = env['VERSION'];
    if (version != null &&
        (!version.contains('-') || version.contains('-beta'))) {
      throw const FormatException('A stable build requires signing');
    }
    return {};
  }
  if (flag != 'true') throw const FormatException('Invalid signing flag');
  final tag = env['VERSION']!;
  if (!RegExp(r'^v[0-9]+\.[0-9]+\.[0-9]+(-beta\.[1-9][0-9]{0,8})?$')
      .hasMatch(tag)) {
    throw const FormatException(
      'Signed packages require a stable or beta version',
    );
  }
  final public = env['GETMAN_UPDATE_PUBLIC_KEY'] ?? '';
  final pin = env['GETMAN_UPDATE_WINDOWS_CERTIFICATE'] ?? '';
  final sequence = int.tryParse(env['GITHUB_RUN_ID'] ?? '') ?? 0;
  if (sequence < 1 ||
      base64Decode(public).length != 32 ||
      base64Encode(base64Decode(public)) != public ||
      (pin.isNotEmpty && !RegExp(r'^[a-fA-F0-9]{40}$').hasMatch(pin))) {
    throw const FormatException('Invalid Getman signing configuration');
  }
  return {
    'GETMAN_SIGN_DESKTOP_UPDATES': true,
    'GETMAN_UPDATE_PUBLIC_KEY': public,
    if (tag.contains('-beta.')) 'GETMAN_UPDATE_BETA': tag.substring(1),
    'GETMAN_UPDATE_SEQUENCE': sequence,
    if (platform == 'windows' && pin.isNotEmpty)
      'GETMAN_UPDATE_WINDOWS_CERTIFICATE': pin,
  };
}

Future<void> main(List<String> args) async {
  final defines = desktopDefines(Platform.environment, args.single);
  await File('desktop-defines.json')
      .writeAsString(jsonEncode(defines), flush: true);
}
