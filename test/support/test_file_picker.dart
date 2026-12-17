// Test adapter for file_picker's federated platform API. Existing dialog
// fixtures supply their choices through the test binary messenger.
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void installTestFilePicker() {
  setUp(() {
    final previous = FilePickerPlatform.instance;
    FilePickerPlatform.instance = _TestFilePicker();
    addTearDown(() => FilePickerPlatform.instance = previous);
  });
}

final class TestPlatformFile extends PlatformFile {
  new({required this.name, this.size, this.bytes, this.path});
  @override
  final String name;
  final int? size;
  final Uint8List? bytes;
  @override
  final String? path;
  @override
  Uri get uri =>
      path == null ? Uri(scheme: 'blob', path: name) : Uri.file(path!);
  @override
  Never get xFile => throw UnsupportedError('XFile is not used by Getman');
  @override
  int? lengthSync() => size;
  @override
  Future<int?> length() => Future.syncValue(size);
  @override
  Stream<Uint8List> readAsByteStream() => Stream.fromFuture(readAsBytes());
  @override
  Future<Uint8List> readAsBytes() {
    if (bytes != null) return Future.syncValue(bytes!);
    if (path != null) return File(path!).readAsBytes();
    throw UnsupportedError('Unreadable file');
  }
}

class _TestFilePicker extends FilePickerPlatform {
  static const _channel = MethodChannel(
    'miguelruivo.flutter.plugins.filepicker',
  );

  Future<List<PlatformFile>> _pick(
    FileType type,
    List<String>? extensions, {
    required bool multiple,
  }) async {
    final files = await _channel.invokeListMethod<Map<Object?, Object?>>(
      type.name,
      {'allowedExtensions': extensions, 'allowMultiple': multiple},
    );
    return [
      for (final file in files ?? const <Map<Object?, Object?>>[])
        TestPlatformFile(
          name: file['name']! as String,
          path: file['path'] as String?,
          bytes: file['bytes'] as Uint8List?,
          size: file['size'] as int?,
        ),
    ];
  }

  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    void Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    final files = await _pick(type, allowedExtensions, multiple: false);
    return files.firstOrNull;
  }

  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    void Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) => _pick(type, allowedExtensions, multiple: true);

  @override
  Future<Uri?> pickDirectory({
    String? dialogTitle,
    String? initialDirectory,
    AndroidOptions androidOptions = const AndroidOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    final path = await _channel.invokeMethod<String>('dir', {
      'dialogTitle': dialogTitle,
    });
    return path == null ? null : Uri.file(path);
  }

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    List<String>? allowedExtensions,
    void Function(FilePickerStatus)? onFileSaving,
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    final path = await _channel.invokeMethod<String>('save', {
      'fileName': fileName,
      'bytes': bytes,
      'dialogTitle': dialogTitle,
      'allowedExtensions': darwinOptions.saveExtensions,
    });
    if (path == null) return null;
    await File(path).writeAsBytes(bytes);
    return Uri.file(path);
  }
}
