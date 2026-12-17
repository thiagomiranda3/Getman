// Verify native analyzer plugin diagnostics against line-specific fixtures.
// Run from the repository root with the same Dart SDK used for the app.
import 'dart:convert';
import 'dart:io';

const _plugin = 'tools/getman_lints';
const _example = '$_plugin/example';

Future<ProcessResult> _dart(String directory, List<String> args) =>
    Process.run(Platform.resolvedExecutable, args, workingDirectory: directory);

Future<void> _checkPlugin(List<String> args) async {
  final result = await _dart(_plugin, args);
  if (result.exitCode != 0) {
    throw StateError('${result.stdout}\n${result.stderr}');
  }
}

Future<void> main() async {
  // Pub resolves the example alongside its parent package.
  await _checkPlugin(['pub', 'get']);
  await _checkPlugin(['analyze', '--fatal-infos', 'lib']);
  final expected = <String>[];
  final rules = <String>{};
  final marker = RegExp(r'^\s*// expect_lint: (.+)$');
  final root = Directory('$_example/lib').absolute;
  await for (final file in root.list(recursive: true)) {
    if (file is! File || !file.path.endsWith('.dart')) continue;
    final lines = await file.readAsLines();
    for (final (index, line) in lines.indexed) {
      final match = marker.firstMatch(line);
      if (match == null) continue;
      for (final code in match[1]!.split(',')) {
        rules.add(code.trim());
        expected.add('${file.path}:${index + 2}:${code.trim()}');
      }
    }
  }
  if (rules.length < 7) throw StateError('Incomplete rule coverage: $rules');

  final result = await _dart(_example, ['analyze', '--format=machine', 'lib']);
  // Analyzer exit 2 denotes warnings, which the negative fixtures require.
  if (result.exitCode != 0 && result.exitCode != 2) {
    throw StateError('${result.stdout}\n${result.stderr}');
  }
  final unexpected = <String>[];
  for (final line in const LineSplitter().convert(result.stdout as String)) {
    final parts = line.split('|');
    if (parts.length < 8) throw FormatException(line);
    final actual = '${parts[3]}:${parts[4]}:${parts[2].toLowerCase()}';
    if (!expected.remove(actual)) unexpected.add(actual);
  }
  if (expected.isNotEmpty || unexpected.isNotEmpty) {
    throw StateError('Missing $expected\nUnexpected $unexpected');
  }
  stdout.writeln(
    'All ${rules.length} architecture rules passed their fixtures.',
  );
}
