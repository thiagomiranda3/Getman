// Pannable image PREVIEW. Only mounted previews own their response's entry
// in Flutter's image cache, including while a second view is paused.
import 'dart:typed_data';

import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/l10n/l10n.dart';

/// Renders an image response from raw bytes, pannable/zoomable on a themed
/// surface. Falls back to a short note if the bytes don't decode.
class ImageResponseView extends StatelessWidget {
  const new({required this.bytes, super.key});
  final Uint8List bytes;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    return ColoredBox(
      color: context.appPalette.codeBackground,
      child: Padding(
        padding: EdgeInsets.all(layout.pagePadding),
        child: InteractiveViewer(child: Center(child: _PreviewPixels(bytes))),
      ),
    );
  }
}

// MemoryImage equality includes runtimeType. Ordinary Image.memory callers
// can own a separate entry even when they use exactly the same buffer.
class _ResponseImage extends MemoryImage {
  const new(super.bytes);
}

class _PreviewPixels extends StatefulWidget {
  // Keep zoom and pan in the parent. A replacement buffer gets a new Image
  // state, including a fresh decode and error lifecycle.
  new(Uint8List bytes)
    : image = _ResponseImage(bytes),
      super(key: ObjectKey(bytes));

  final _ResponseImage image;

  @override
  State<_PreviewPixels> createState() => _PreviewPixelsState();
}

class _PreviewPixelsState extends State<_PreviewPixels> {
  // A paused Image can release its stream listener without leaving the tree.
  // Count owners, rather than testing whether the cache considers a key live.
  static final _owners = Expando<int>();

  @override
  void initState() {
    super.initState();
    final bytes = widget.image.bytes;
    _owners[bytes] = (_owners[bytes] ?? 0) + 1;
  }

  @override
  void dispose() {
    final bytes = widget.image.bytes;
    final left = _owners[bytes]! - 1;
    _owners[bytes] = left == 0 ? null : left;
    if (left == 0) imageCache.evict(widget.image);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Image(
    image: widget.image,
    fit: BoxFit.contain,
    errorBuilder: (context, error, stack) => Text(
      context.l10n.decodeImage,
      style: TextStyle(color: Theme.of(context).colorScheme.error),
    ),
  );
}
