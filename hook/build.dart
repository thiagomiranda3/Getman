// Build the same dependency-free kernels for each desktop target requested
// by Flutter. The browser loads a separate wasm32 build in a dedicated Worker.
import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';

Future<void> main(List<String> args) async {
  await build(args, (input, output) async {
    if (!input.config.buildCodeAssets) return;
    final code = input.config.code;
    final target = switch ((code.targetOS, code.targetArchitecture)) {
      (OS.macOS, Architecture.arm64) => 'aarch64-apple-darwin',
      (OS.macOS, Architecture.x64) => 'x86_64-apple-darwin',
      (OS.windows, Architecture.x64) => 'x86_64-pc-windows-msvc',
      (OS.linux, Architecture.x64) => 'x86_64-unknown-linux-gnu',
      _ => null,
    };
    if (target == null) return;
    final root = input.packageRoot.resolve('native/getman_core/');
    for (final file in [
      'Cargo.toml',
      'Cargo.lock',
      'src/lib.rs',
      'src/json.rs',
      'src/document.rs',
    ]) {
      output.dependencies.add(root.resolve(file));
    }
    final home =
        Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];
    final local = File(
      '${home ?? ''}/.cargo/bin/cargo${Platform.isWindows ? '.exe' : ''}',
    );
    final dir = input.outputDirectory.resolve('cargo/');
    final result = await Process.run(
      home != null && local.existsSync() ? local.path : 'cargo',
      [
        'build',
        '--locked',
        '--offline',
        '--release',
        '--target',
        target,
        '--target-dir',
        dir.toFilePath(),
      ],
      workingDirectory: root.toFilePath(),
      environment: {
        if (code.targetOS == OS.macOS) 'MACOSX_DEPLOYMENT_TARGET': '12.0',
      },
    );
    if (result.exitCode != 0) {
      throw StateError(
        'Cannot build Getman Core for $target. Check rustup '
        'target list --installed.\n${result.stderr}',
      );
    }
    final name = code.targetOS.dylibFileName('getman_core');
    output.assets.code.add(
      CodeAsset(
        package: input.packageName,
        name: 'core/processing/engine_io.dart',
        linkMode: DynamicLoadingBundled(),
        file: dir.resolve('$target/release/$name'),
      ),
    );
  });
}
