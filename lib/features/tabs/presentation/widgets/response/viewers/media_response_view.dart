// PREVIEW viewer for a video/audio response: writes the bytes to a temp file
// (writeMediaTempFile, web-safe conditional import) and plays it via
// media_kit. Falls back to BinaryResponseView on web (the stub throws) or any
// player init failure (headless test VM, missing native libs). Because the
// media panel keys viewers by kind rather than by response, a re-send reuses
// this element — didUpdateWidget compares widget.bytes by identity and
// restarts the player on change. A separate load number distinguishes two
// visits to the same bytes. Each load owns its file and releases its player
// before attempting deletion, even on an abandoned or failed open.
import 'dart:async';
import 'dart:typed_data';

import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/utils/response_media.dart';
import 'package:getman/features/tabs/presentation/widgets/response/media_preview_tab.dart';
import 'package:getman/features/tabs/presentation/widgets/response/viewers/binary_response_view.dart';
import 'package:getman/features/tabs/presentation/widgets/response/viewers/media_temp_file.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

/// Operations that allocate the native resources for a single preview.
/// The web implementation of the file writer triggers the binary fallback.
class MediaPreviewSource {
  const new();

  Future<String> write(Uint8List bytes, String extension) =>
      writeMediaTempFile(bytes, extension);

  MediaPreviewPlayer createPlayer() {
    MediaKit.ensureInitialized();
    return MediaPreviewPlayer();
  }

  VideoController createVideoController(Player player) =>
      VideoController(player);

  Future<void> remove(String path) => deleteMediaTempFile(path);
}

/// Controls from both the audio toolbar and media_kit's video player call
/// play or playOrPause. A hidden preview revokes any pending play. Showing
/// it again never authorizes playback until the user presses play.
class MediaPreviewPlayer extends Player {
  new({super.platformPlayer}) {
    _playing = stream.playing.listen((playing) {
      if (playing && !_allowed) unawaited(_silence());
    });
  }

  late final StreamSubscription<bool> _playing;
  VoidCallback? _onFailure;
  bool _visible = true;
  int _visit = 0;
  int _playVisit = 0;
  int _commands = 0;
  Completer<void>? _drained;
  Future<void>? _pausing;

  bool get _allowed => _playVisit == _visit;

  void setVisible({required bool visible}) {
    if (visible == _visible) return;
    _visible = visible;
    if (!visible) {
      _visit++;
      unawaited(_silence());
    }
  }

  Future<void> _silence() async {
    if (!state.playing) return;
    await (_pausing ??= _pause());
  }

  Future<void> _pause() async {
    try {
      await super.pause();
    } on Object {
      // Audio must not continue behind a different request. If this
      // backend refuses to pause, retire just its preview.
      if (!_allowed && state.playing) _onFailure?.call();
    } finally {
      _pausing = null;
    }
  }

  @override
  Future<void> play() => _request(super.play);

  @override
  Future<void> playOrPause() {
    final pausing = _pausing;
    if (pausing != null && state.playing) return pausing;
    return _request(super.playOrPause);
  }

  Future<void> _request(Future<void> Function() command) async {
    if (!_visible) return;
    final visit = _visit;
    _playVisit = visit;
    _commands++;
    try {
      // Play can be enabled before a previous native pause resolves.
      if (_pausing case final pausing?) await pausing;
      if (visit == _visit) await command();
    } on Object {
      if (visit == _visit) _onFailure?.call();
    } finally {
      if (!_allowed) await _silence();
      _commands--;
      if (_commands == 0) _drained?.complete();
    }
  }

  @override
  Future<void> dispose() async {
    _onFailure = null;
    setVisible(visible: false);
    if (_commands > 0) {
      _drained = Completer<void>();
      await _drained!.future;
    }
    if (_pausing case final pausing?) await pausing;
    unawaited(_playing.cancel());
    await super.dispose();
  }
}

/// Plays a video/audio response via media_kit. Bytes are written to a temp
/// file via [writeMediaTempFile] and opened. On web (stub throws) or on any
/// init failure (test VM, missing native libs), degrades to the binary save
/// card.
class MediaResponseView extends StatefulWidget {
  const new({
    required this.bytes,
    required this.isVideo,
    required this.contentType,
    required this.url,
    this.source = const MediaPreviewSource(),
    super.key,
  });

  final Uint8List bytes;
  final bool isVideo;
  final String? contentType;
  final String? url;
  final MediaPreviewSource source;

  @override
  State<MediaResponseView> createState() => _MediaResponseViewState();
}

class _MediaResponseViewState extends State<MediaResponseView>
    with WidgetsBindingObserver {
  MediaPreviewPlayer? _player;
  VideoController? _videoController;
  bool _failed = false;
  int _generation = 0;
  bool _onStage = false;
  bool _needsFile = true;
  bool _fullscreen = false;
  bool _windowVisible = true;

  bool get _visible => _windowVisible && (_onStage || _fullscreen);

  /// Path of the temp file the current player is playing from — tracked so it
  /// can be deleted when the player restarts (didUpdateWidget) or unmounts.
  /// Only set when the latest load finishes; abandoned loads delete
  /// their own file locally in [_start].
  String? _tempFilePath;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _windowVisible = _isVisible(WidgetsBinding.instance.lifecycleState);
  }

  // Inactive can mean moving focus to a different desktop window while
  // Getman is still visible. Only an actual hide interrupts playback.
  static bool _isVisible(AppLifecycleState? state) =>
      state != AppLifecycleState.hidden &&
      state != AppLifecycleState.paused &&
      state != AppLifecycleState.detached;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _windowVisible = _isVisible(state);
    _player?.setVisible(visible: _visible);
    if (_visible && _needsFile) {
      // A reply may have been replaced while frames were suspended.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _startWhenVisible();
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _refreshVisibility();
  }

  void _refreshVisibility() {
    _onStage = MediaPreviewTab.onStage(context);
    _player?.setVisible(visible: _visible);
    _startWhenVisible();
  }

  void _startWhenVisible() {
    if (!_needsFile || !_visible) return;
    _needsFile = false;
    unawaited(_start());
  }

  @override
  void didUpdateWidget(MediaResponseView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A re-send reuses this element (the panel keys viewers by kind, not by
    // response) — without a restart the old temp file keeps playing.
    if (!identical(oldWidget.bytes, widget.bytes) ||
        oldWidget.isVideo != widget.isVideo ||
        oldWidget.source != widget.source) {
      // Invalidate the old load even if its replacement stays offstage.
      _generation++;
      _discard(oldWidget.source);
      _failed = false;
      _needsFile = true;
      _refreshVisibility();
    }
  }

  void _discard(MediaPreviewSource source) {
    unawaited(_release(source, _player, _tempFilePath));
    _player = null;
    _videoController = null;
    _fullscreen = false;
    _tempFilePath = null;
  }

  // Some platforms keep the file locked during playback. A failed native
  // shutdown should neither block a new preview nor skip file cleanup.
  static Future<void> _release(
    MediaPreviewSource source,
    Player? player,
    String? path,
  ) async {
    try {
      if (player != null) await player.dispose();
    } on Object {
      // Best effort. The file helper also tolerates a lingering lock.
    }
    if (path != null) await source.remove(path);
  }

  Future<void> _start() async {
    final generation = _generation;
    bool current() => mounted && generation == _generation;
    final source = widget.source;
    String? path;
    MediaPreviewPlayer? player;
    var accepted = false;
    try {
      final ext = mediaExtension(
        contentType: widget.contentType,
        url: widget.url,
      );
      path = await source.write(widget.bytes, ext);
      if (!current()) return;
      if (!_visible) {
        // The file write cannot be cancelled. Release it in finally and
        // leave the decoder unopened unless the user returns.
        _needsFile = true;
        return;
      }
      player = source.createPlayer();
      final vc = widget.isVideo ? source.createVideoController(player) : null;
      await player.open(Media(Uri.file(path).toString()), play: false);
      if (!current()) return;
      final active = player;
      active
        .._onFailure = () {
          if (!current() || !identical(_player, active)) return;
          _discard(source);
          setState(() => _failed = true);
        }
        ..setVisible(visible: _visible);
      setState(() {
        _player = active;
        _videoController = vc;
        _tempFilePath = path;
      });
      accepted = true;
    } on Object {
      if (current()) setState(() => _failed = true);
    } finally {
      if (!accepted) await _release(source, player, path);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _discard(widget.source);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final player = _player;
    if (_failed) {
      return BinaryResponseView(
        bytes: widget.bytes,
        contentType: widget.contentType,
        url: widget.url,
        placeholderBody: '',
      );
    }
    if (player == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (widget.isVideo && _videoController != null) {
      return Video(
        controller: _videoController!,
        // One lifecycle owner for both transports, including the fullscreen
        // route (which mutes the TickerMode of its own inline preview).
        pauseUponEnteringBackgroundMode: false,
        onEnterFullscreen: () {
          if (identical(player, _player)) _fullscreen = true;
          return defaultEnterNativeFullscreen();
        },
        onExitFullscreen: () {
          if (identical(player, _player)) {
            _fullscreen = false;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && identical(player, _player)) {
                player.setVisible(visible: _visible);
              }
            });
          }
          return defaultExitNativeFullscreen();
        },
      );
    }
    return _AudioTransport(player: player);
  }
}

/// Minimal play/pause + seek bar for audio.
class _AudioTransport extends StatelessWidget {
  const new({required this.player});

  final Player player;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    // open() can publish the duration before this widget subscribes.
    // Seed each stream from the already-open player's current state.
    final state = player.state;
    return Padding(
      padding: EdgeInsets.all(layout.pagePadding),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          StreamBuilder<bool>(
            stream: player.stream.playing,
            initialData: state.playing,
            builder: (context, snap) {
              final playing = snap.data ?? false;
              return IconButton(
                key: const ValueKey('audio_play_pause'),
                iconSize: layout.iconSize,
                icon: Icon(playing ? Icons.pause_circle : Icons.play_circle),
                onPressed: player.playOrPause,
              );
            },
          ),
          StreamBuilder<Duration>(
            stream: player.stream.position,
            initialData: state.position,
            builder: (context, posSnap) {
              return StreamBuilder<Duration>(
                stream: player.stream.duration,
                initialData: state.duration,
                builder: (context, durSnap) {
                  final dur = durSnap.data ?? Duration.zero;
                  final pos = posSnap.data ?? Duration.zero;
                  final maxMs = dur.inMilliseconds == 0
                      ? 1.0
                      : dur.inMilliseconds.toDouble();
                  return Slider(
                    value: pos.inMilliseconds
                        .clamp(0, maxMs.toInt())
                        .toDouble(),
                    max: maxMs,
                    onChanged: (v) =>
                        player.seek(Duration(milliseconds: v.toInt())),
                  );
                },
              );
            },
          ),
        ],
      ),
    );
  }
}
