import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:jiruhub/utils/log.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path/path.dart' as p;

/// The shader order matters: restore lines at the input resolution first.
enum EpisodeAnime4K {
  off([]),
  light(['Anime4K_Restore_CNN_S.glsl']),
  balanced(['Anime4K_Restore_CNN_M.glsl', 'Anime4K_Upscale_CNN_x2_S.glsl']),
  high(['Anime4K_Restore_CNN_M.glsl', 'Anime4K_Upscale_CNN_x2_M.glsl']);

  const EpisodeAnime4K(this.shaders);
  final List<String> shaders;

  static EpisodeAnime4K fromSetting(Object? value) =>
      values.firstWhere((preset) => preset.name == value, orElse: () => off);

  bool get upscale => this == balanced || this == high;
}

typedef _Size = ({int width, int height});

// Use display dimensions, preserving the source aspect ratio and rotation.
// Avoid doubling a 1440p/4K input or allocating an oversized intermediate.
_Size? _anime4KInput(VideoParams params) {
  final w = params.dw ?? 0, h = params.dh ?? 0;
  bool fits(int x, int y) =>
      x > 0 && y > 0 && ((x <= 1920 && y <= 1080) || (x <= 1080 && y <= 1920));
  if (!fits(w, h) || !fits(params.w ?? w, params.h ?? h)) return null;
  return params.rotate == 90 || params.rotate == 270
      ? (width: h, height: w)
      : (width: w, height: h);
}

/// Leave the user's decoder, stream, subtitles and existing shaders alone.
Future<void> attachEpisodeAnime4K(
  NativePlayer native,
  VideoController video,
  EpisodeAnime4K preset, {
  AssetBundle? assets,
  Stream<void>? checks,
}) async {
  if (preset == EpisodeAnime4K.off || native.disposed) return;
  try {
    // Register after media_kit_video installs its own source-size listener.
    await video.platform.future;
    if (native.disposed) return;
    final existing = await native.getProperty(_key);
    if (native.disposed || existing.isNotEmpty) return;
    final session = _Session(native, video, preset, assets ?? rootBundle);
    native.release.add(session.dispose);
    await session.start(
      checks ?? Stream<void>.periodic(const Duration(seconds: 2)),
    );
  } catch (error) {
    logger.warning(
      '[Anime4K] Unavailable (${error.runtimeType}), using original video.',
    );
  }
}

const _key = 'glsl-shaders';

class _Session {
  _Session(this.native, this.video, this.preset, this.assets);

  final NativePlayer native;
  final VideoController video;
  final EpisodeAnime4K preset;
  final AssetBundle assets;
  final _drops = _FrameDrops();
  final _separator = Platform.isWindows ? ';' : ':';
  Directory? _directory;
  List<String>? _paths;
  _Size? _active;
  bool _waitingForTexture = false;
  bool _closed = false;
  bool get _stopped => _closed || native.disposed;
  Future<void> _pending = Future.value();
  late final StreamSubscription<VideoParams> _params;
  late final StreamSubscription<void> _checks;

  Future<void> start(Stream<void> checks) {
    _params = native.stream.videoParams.listen((_) => _schedule());
    _checks = checks.listen((_) => _schedule(check: true));
    return _schedule();
  }

  Future<String> _read(String key) =>
      native.getProperty(key, waitForInitialization: false);

  // Serialize adaptive quality changes, sampling and player shutdown.
  Future<void> _schedule({bool check = false}) {
    return _pending = _pending.then((_) async {
      if (_stopped) return;
      try {
        if (!check) await Future<void>.delayed(Duration.zero);
        if (!_stopped) await _update(check);
      } catch (error) {
        if (!_stopped) {
          await _disable('enhancement unavailable (${error.runtimeType})');
        }
      }
    });
  }

  Future<List<String>> _copyShaders() async {
    final dir = _directory = await Directory.systemTemp.createTemp(
      'sameeri-anime4k-',
    );
    if (dir.path.contains(_separator)) {
      throw const FormatException('Invalid shader path');
    }
    final files = <String>[];
    for (final name in preset.shaders) {
      final data = await assets.load('assets/anime4k/$name');
      final file = File(p.join(dir.path, name));
      await file.writeAsBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
      files.add(file.path);
    }
    return files;
  }

  Future<void> _update(bool check) async {
    final size = _anime4KInput(native.state.videoParams);
    if (size == null) return _reset();
    if (!check && size == _active) return;

    // A hardware request can silently fall back to software. Require a
    // confirmed decoder too, even on machines with a physical adapter.
    final decoder = await _read('hwdec-current');
    if (_stopped) return;
    if (decoder.isEmpty || decoder == 'no' || decoder == 'none') {
      if (_active != null) await _reset();
      return; // The decoder may still be starting. Retry on a later sample.
    }
    if (size == _active) {
      final rect = video.rect.value;
      if (preset.upscale &&
          (rect?.width != size.width * 2 || rect?.height != size.height * 2)) {
        // setSize completes before Flutter receives the resized texture.
        // A periodic check can coincide with an adaptive stream switch.
        if (_waitingForTexture) {
          _waitingForTexture = false;
          return;
        }
        return _disable('2x texture unavailable');
      }
      _waitingForTexture = false;
      final count = int.tryParse(await _read('frame-drop-count'));
      if (!_stopped && _drops.overloaded(native.state, count)) {
        await _disable('sustained frame drops');
      }
      return;
    }

    if (_active == null) {
      final paths = _paths ??= await _copyShaders();
      if (_stopped) return;
      if ((await _read(_key)).isNotEmpty) {
        return _disable('existing shader chain');
      }
      if (_stopped) return;
      _active = size;
      await native.setProperty(
        _key,
        paths.join(_separator),
        waitForInitialization: false,
      );
      if (_stopped) return;
      // NativePlayer.setProperty does not return mpv's error code.
      final loaded = await _read(_key);
      if (!paths.every(loaded.contains)) {
        return _disable('shader list rejected');
      }
    }
    if (_stopped) return;
    _active = size;
    _drops.reset();
    if (preset.upscale) {
      _waitingForTexture = true;
      await video.setSize(width: size.width * 2, height: size.height * 2);
    }
    logger.info('[Anime4K] ${preset.name} for ${size.width}x${size.height}');
  }

  Future<void> _reset() async {
    if (_active == null || _stopped) return;
    _active = null;
    _drops.reset();
    try {
      await native.setProperty(_key, '', waitForInitialization: false);
    } finally {
      if (preset.upscale && !_stopped) await video.setSize();
    }
  }

  Future<void> _disable(String reason) async {
    logger.warning('[Anime4K] $reason, returning to original video.');
    try {
      await _reset();
    } catch (_) {
      // The player may be closing while a texture message is in flight.
    }
    _closed = true;
    await _checks.cancel();
    await _params.cancel();
  }

  Future<void> dispose() async {
    _closed = true;
    await _params.cancel();
    await _checks.cancel();
    await _pending;
    try {
      await _directory?.delete(recursive: true);
    } on FileSystemException {
      logger.warning('[Anime4K] Could not remove temporary shaders.');
    }
  }
}

/// Ignore startup drops, counter resets, pauses, buffering and seeks.
/// Two consecutive 2-second intervals losing at least 4 frames each
/// suspend the enhancement until this player is closed.
class _FrameDrops {
  int? _previous;
  Duration _position = Duration.zero;
  int _badIntervals = 0;

  void reset() {
    _previous = null;
    _badIntervals = 0;
  }

  bool overloaded(PlayerState state, int? count) {
    if (count == null ||
        count < 0 ||
        !state.playing ||
        state.buffering ||
        state.completed) {
      reset();
      return false;
    }
    final previous = _previous;
    final elapsed = (state.position - _position).inMilliseconds;
    _previous = count;
    _position = state.position;
    if (previous == null ||
        elapsed < 1000 * state.rate ||
        elapsed > 3000 * state.rate ||
        count - previous < 4) {
      _badIntervals = 0;
      return false;
    }
    return ++_badIntervals >= 2;
  }
}
