// Never invoke these synchronous FFI functions from the UI isolate.
// Ownership stays in Rust until the output is copied to a Dart value.
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:getman/core/processing/unicode_find.dart';

@Native<Pointer<Uint16> Function(Size)>(symbol: 'gm_alloc')
external Pointer<Uint16> _allocate(int count);

@Native<Void Function(Pointer<Uint16>, Size)>(symbol: 'gm_free')
external void _release(Pointer<Uint16> ptr, int count);

@Native<Pointer<Uint16> Function(Uint32, Pointer<Uint16>, Size, Size)>(
  symbol: 'gm_process',
)
external Pointer<Uint16> _run(
  int op,
  Pointer<Uint16> ptr,
  int count,
  int split,
);

Future<Object?> process(
  int op,
  String source,
  String other,
  List<String>? labels, [
  Uint8List? bytes,
]) => Isolate.run(
  () => _process(op, source, other, labels),
  debugName: 'getman.core.$op',
);

Object? _process(int op, String left, String right, List<String>? labels) {
  var source = left;
  final other = switch (op) {
    4 => foldFindText(right),
    5 => right.toLowerCase(),
    _ => right,
  };
  if (op == 5 && labels != null) {
    if (labels.isEmpty || labels.any((s) => s.contains('\u0000'))) return null;
    source = labels.map((s) => s.toLowerCase()).join('\u0000');
  }
  final size = source.length + other.length;
  if (size == 0 || size > 64 * 1024 * 1024) return null;
  if (op == 4) source = foldFindText(source);
  final Pointer<Uint16> input;
  try {
    input = _allocate(size);
    // Unsupported builds can run entirely on Dart.
    // ignore: avoid_catching_errors
  } on ArgumentError {
    return null;
  }
  if (input == nullptr) return null;
  // Task 13 shares the pretty kernel. Distinguish a completed call
  // that declined this input from an unavailable native library.
  final preview = op == 13;
  final Pointer<Uint16> output;
  try {
    final words = input.asTypedList(size)
      ..setRange(0, source.length, source.codeUnits);
    if (other.isNotEmpty) words.setRange(source.length, size, other.codeUnits);
    output = _run(preview ? 1 : op, input, size, source.length);
  } finally {
    _release(input, size);
  }
  if (output == nullptr) return preview ? '' : null;
  final count = output[0] + (output[1] << 16);
  try {
    final words = (output + 2).asTypedList(count);
    if (op <= 2 || op == 12 || preview) return String.fromCharCodes(words);
    if (op == 6) return Uint16List.fromList(words);
    final values = Uint32List(count ~/ 2);
    values.buffer.asUint16List().setAll(0, words);
    return values;
  } finally {
    _release(output, count + 2);
  }
}
