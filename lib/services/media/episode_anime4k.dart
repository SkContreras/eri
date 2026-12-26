import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show PlatformDispatcher, Size;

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
typedef _Plan = ({_Size input, _Size? output});

const _detailShader = 'Sameeri_Detail.glsl';

enum Anime4KMode {
  off,
  checking,
  restore,
  detail,
  upscale,
  noGpu,
  paused,
  unavailable,
}

typedef Anime4KStatus = ({Anime4KMode mode, int? height});

const anime4KOff = (mode: Anime4KMode.off, height: null);

enum Anime4KNotice {
  restoreOnly(
    'Anime4K · Solo restauración para esta pantalla',
    'Anime4K · Restore only for this display',
  ),
  unavailable(
    'Anime4K no disponible · Vídeo original',
    'Anime4K unavailable · Original video',
  ),
  noGpu(
    'Anime4K inactivo · Sin aceleración de vídeo',
    'Anime4K inactive · No video acceleration',
  ),
  performance(
    'Anime4K desactivado para mantener la reproducción fluida',
    'Anime4K disabled to keep playback smooth',
  );

  const Anime4KNotice(this.es, this.en);
  final String es;
  final String en;
}

Size? _displaySize() => PlatformDispatcher.instance.implicitView?.display.size;

// Display.size is in physical pixels, independent of DPI scaling and window
// size. Both shader WHEN conditions are strictly greater than 1.200.
_Size? _fitOutput(_Size source, VideoParams params, Size? display) {
  if (display == null || display.isEmpty || !display.isFinite) return null;
  final w = math.min(source.width * 2, display.width.floor());
  final h = math.min(source.height * 2, display.height.floor());
  final width = math.min(w, (source.width * h / source.height).round());
  final height = math.min(h, (source.height * w / source.width).round());
  // Anamorphic sources can have a wider coded MAIN plane than their
  // display dimensions. The shader tests the plane before aspect correction.
  final rotated = params.rotate == 90 || params.rotate == 270;
  final codedW = (rotated ? params.h : params.w) ?? 0;
  final codedH = (rotated ? params.w : params.h) ?? 0;
  if (width * 5 <= math.max(source.width, codedW) * 6 ||
      height * 5 <= math.max(source.height, codedH) * 6) {
    return null;
  }
  return (width: width, height: height);
}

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
  Size? Function() displaySize = _displaySize,
  void Function(Anime4KNotice)? onNotice,
  void Function(Anime4KStatus)? onStatus,
}) async {
  if (native.disposed) return;
  if (preset == EpisodeAnime4K.off) {
    onStatus?.call(anime4KOff);
    return;
  }
  onStatus?.call((mode: Anime4KMode.checking, height: null));
  try {
    // Wait for media_kit_video to publish the first non-empty texture ID.
    // Requesting 2x during registration can retire a surface still in use.
    // This runs independently of player.open and must not delay startup.
    await video.platform.future;
    if (native.disposed) return;
    await video.waitUntilFirstFrameRendered;
    if (native.disposed) return;
    final existing = await native.getProperty(_key);
    if (native.disposed) return;
    if (existing.isNotEmpty) {
      onStatus?.call((mode: Anime4KMode.unavailable, height: null));
      onNotice?.call(Anime4KNotice.unavailable);
      return;
    }
    final session = _Session(
      native,
      video,
      preset,
      assets ?? rootBundle,
      displaySize,
      onNotice,
      onStatus,
    );
    native.release.add(session.dispose);
    await session.start(
      checks ?? Stream<void>.periodic(const Duration(seconds: 2)),
    );
  } catch (error) {
    if (!native.disposed) {
      onStatus?.call((mode: Anime4KMode.unavailable, height: null));
      onNotice?.call(Anime4KNotice.unavailable);
    }
    logger.warning(
      '[Anime4K] Unavailable (${error.runtimeType}), using original video.',
    );
  }
}

const _key = 'glsl-shaders';

class _Session {
  _Session(
    this.native,
    this.video,
    this.preset,
    this.assets,
    this.displaySize,
    this.onNotice,
    this.onStatus,
  );

  final NativePlayer native;
  final VideoController video;
  final EpisodeAnime4K preset;
  final AssetBundle assets;
  final Size? Function() displaySize;
  final void Function(Anime4KNotice)? onNotice;
  final void Function(Anime4KStatus)? onStatus;
  Anime4KStatus _status = (mode: Anime4KMode.checking, height: null);
  String? _loadedShaders;
  Anime4KNotice? _lastNotice;
  final _playback = _PlaybackMonitor();
  final _separator = Platform.isWindows ? ';' : ':';
  Directory? _directory;
  List<String>? _paths;
  _Plan? _active;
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

  void _report(Anime4KMode mode, [int? height]) {
    final status = (mode: mode, height: height);
    if (_stopped || _status == status) return;
    _status = status;
    onStatus?.call(status);
  }

  // A requested preset does not imply that the new surface exists yet.
  bool _confirmTexture(_Plan plan) {
    final target = plan.output ?? plan.input;
    final rect = video.rect.value;
    if (rect?.width != target.width || rect?.height != target.height) {
      _report(Anime4KMode.checking);
      return false;
    }
    final mode = plan.output != null
        ? Anime4KMode.upscale
        : preset == EpisodeAnime4K.high
        ? Anime4KMode.detail
        : Anime4KMode.restore;
    _report(mode, target.height);
    return true;
  }

  void _notify(Anime4KNotice? value) {
    if (value == Anime4KNotice.noGpu) _report(Anime4KMode.noGpu);
    if (value == Anime4KNotice.unavailable) _report(Anime4KMode.unavailable);
    if (value == Anime4KNotice.performance) _report(Anime4KMode.paused);
    if (_stopped || value == _lastNotice) return;
    _lastNotice = value;
    if (value != null) onNotice?.call(value);
  }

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
    for (final name in [
      ...preset.shaders,
      if (preset == EpisodeAnime4K.high) _detailShader,
    ]) {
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
    final params = native.state.videoParams;
    // stop() and open() publish empty parameters. The last texture may be
    // retiring. Do not ask Windows to resize it during this transition.
    if ((params.dw ?? 0) <= 0 || (params.dh ?? 0) <= 0) {
      _report(Anime4KMode.checking);
      _playback.reset();
      return;
    }
    final size = _anime4KInput(params);
    if (size == null) {
      await _reset();
      _notify(Anime4KNotice.unavailable);
      return;
    }
    final output = preset.upscale
        ? _fitOutput(size, params, displaySize())
        : null;
    final plan = (input: size, output: output);

    // A hardware request can silently fall back to software. Require a
    // confirmed decoder too, even on machines with a physical adapter.
    final decoder = await _read('hwdec-current');
    if (_stopped || native.state.videoParams != params) return;
    if (decoder.isEmpty || decoder == 'no' || decoder == 'none') {
      // Once playback has started, don't toggle between two texture sizes
      // every time a failing decoder briefly reports hardware again.
      if (_active != null) {
        return _disable('lost hardware acceleration', Anime4KNotice.noGpu);
      }
      if (check) _notify(Anime4KNotice.noGpu);
      return; // The decoder may still be starting. Retry on a later sample.
    }
    if (plan == _active) {
      if (await _read(_key) != _loadedShaders) {
        // Never erase a replacement shader chain set elsewhere.
        _loadedShaders = null;
        return _disable('shader chain changed');
      }
      if (_stopped || native.state.videoParams != params) return;
      final ready = _confirmTexture(plan);
      if (!check) return;
      if (output != null && !ready) {
        // setSize completes before Flutter receives the resized texture.
        // A periodic check can coincide with an adaptive stream switch.
        if (_waitingForTexture) {
          _waitingForTexture = false;
          return;
        }
        return _disable('requested texture unavailable');
      }
      _waitingForTexture = false;
      final count = int.tryParse(await _read('frame-drop-count'));
      if (_stopped) return;
      final sync = double.tryParse(await _read('avsync'));
      if (_stopped) return;
      final reason = _playback.sample(native.state, count, sync);
      if (reason != null) await _disable(reason, Anime4KNotice.performance);
      return;
    }

    final previous = _active;
    _report(Anime4KMode.checking);
    if (previous == null || (previous.output == null) != (output == null)) {
      final files = _paths ??= await _copyShaders();
      final paths = [
        files.first,
        if (output != null)
          files[1]
        else if (preset == EpisodeAnime4K.high)
          files.last,
      ];
      if (_stopped || native.state.videoParams != params) return;
      if (await _read(_key) != (_loadedShaders ?? '')) {
        _loadedShaders = null;
        return _disable('existing shader chain');
      }
      if (_stopped || native.state.videoParams != params) return;
      await native.setProperty(
        _key,
        paths.join(_separator),
        waitForInitialization: false,
      );
      if (_stopped) return;
      _active = plan;
      // NativePlayer.setProperty does not return mpv's error code.
      final loaded = await _read(_key);
      _loadedShaders = loaded;
      if (!paths.every(loaded.contains) ||
          files.where((file) => !paths.contains(file)).any(loaded.contains)) {
        return _disable('shader list rejected');
      }
    }
    if (_stopped || native.state.videoParams != params) return;
    _active = plan;
    _playback.reset();
    _waitingForTexture = output != null;
    if (output != null) {
      // media_kit_video 2.0.1 sends new source dimensions to the plugin
      // but caches our last explicit size. Invalidate that cache when a
      // different input is capped to the same output.
      if (previous?.output == output && previous?.input != size) {
        await video.setSize();
        if (_stopped || native.state.videoParams != params) return;
      }
      await video.setSize(width: output.width, height: output.height);
    } else if (previous?.output != null) {
      await video.setSize();
    }
    if (_stopped || native.state.videoParams != params) return;
    _confirmTexture(plan);
    _notify(
      preset == EpisodeAnime4K.balanced && output == null
          ? Anime4KNotice.restoreOnly
          : null,
    );
    final target = output ?? size;
    logger.info(
      '[Anime4K] ${preset.name} for ${size.width}x${size.height} -> ${target.width}x${target.height}',
    );
  }

  Future<void> _reset() async {
    final active = _active;
    if (active == null || _stopped) return;
    _active = null;
    _playback.reset();
    try {
      if (_loadedShaders != null &&
          await _read(_key) == _loadedShaders &&
          !_stopped) {
        await native.setProperty(_key, '', waitForInitialization: false);
      }
    } finally {
      _loadedShaders = null;
      if (active.output != null &&
          !_stopped &&
          (native.state.videoParams.dw ?? 0) > 0) {
        await video.setSize();
      }
    }
  }

  Future<void> _disable(
    String reason, [
    Anime4KNotice notice = Anime4KNotice.unavailable,
  ]) async {
    logger.warning('[Anime4K] $reason, returning to original video.');
    try {
      await _reset();
    } catch (_) {
      // The player may be closing while a texture message is in flight.
    }
    _notify(notice);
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

/// A frozen output can leave mpv's drop counter unchanged. Sample the
/// playback clock and A/V drift independently of the optional counter.
class _PlaybackMonitor {
  int? _previous;
  Duration? _position;
  int _drops = 0, _stalls = 0, _drift = 0;

  void reset() {
    _previous = null;
    _position = null;
    _drops = _stalls = _drift = 0;
  }

  String? sample(PlayerState state, int? count, double? sync) {
    if (!state.playing ||
        state.buffering ||
        state.completed ||
        state.rate <= 0 ||
        state.position <= Duration.zero) {
      reset();
      return null;
    }
    final previous = _previous;
    final last = _position;
    _previous = count != null && count >= 0 ? count : null;
    _position = state.position;
    if (last == null) return null;
    final elapsed = (state.position - last).inMilliseconds;
    if (elapsed < 0 || elapsed > 3000 * state.rate) {
      _drops = _stalls = _drift = 0;
      return null;
    }
    // Require two consecutive two-second intervals of the same symptom.
    _stalls = elapsed == 0 ? _stalls + 1 : 0;
    _drift = sync != null && sync.isFinite && sync.abs() >= .5 ? _drift + 1 : 0;
    _drops =
        previous != null &&
            count != null &&
            count - previous >= 4 &&
            elapsed >= 1000 * state.rate
        ? _drops + 1
        : 0;
    if (_stalls >= 2) return 'playback clock stalled';
    if (_drift >= 2) return 'sustained audio/video desync';
    if (_drops >= 2) return 'sustained frame drops';
    return null;
  }
}
