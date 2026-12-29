import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show AppLifecycleState, PlatformDispatcher, Size;

import 'package:flutter/foundation.dart' show ChangeNotifier, Listenable, compute;
import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:flutter/services.dart';
import 'package:jiruhub/utils/log.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path/path.dart' as p;

import 'episode_anime4k_policy.dart';
import 'episode_mpv_options.dart';
import 'episode_restoration_filters.dart';
import 'episode_video_viewport.dart';
import 'frame_assessment.dart';
import 'restoration_settings.dart';
import 'video_output_status.dart';

export 'episode_anime4k_policy.dart' show EpisodeAnime4K, EpisodeVideoDetail;

enum Anime4KNotice {
  restoreOnly(
    'Anime4K · Solo restauración para este tamaño',
    'Anime4K · Restore only at this size',
  ),
  unavailable(
    'Anime4K no disponible · Vídeo original',
    'Anime4K unavailable · Original video',
  ),
  noGpu(
    'Anime4K inactivo · Sin aceleración de vídeo',
    'Anime4K inactive · No video acceleration',
  ),
  vanguard(
    'Anime4K en pausa por compatibilidad con Vanguard',
    'Anime4K paused for Vanguard compatibility',
  ),
  reduced(
    'Anime4K · Calidad ajustada para mantener la fluidez',
    'Anime4K · Quality adjusted for smoother playback',
  ),
  modelFallback(
    'Remaster IA no disponible · Se usa Anime4K',
    'AI remaster unavailable · Using Anime4K',
  ),
  slowModel(
    'Remaster IA no mantiene el ritmo · Se usa Anime4K',
    'AI remaster too slow · Using Anime4K',
  ),
  temporalFallback(
    'Limpieza temporal no disponible · Se usa limpieza espacial',
    'Temporal filter unavailable · Using spatial cleanup',
  ),
  performance(
    'Anime4K desactivado para mantener la reproducción fluida',
    'Anime4K disabled to keep playback smooth',
  );

  const Anime4KNotice(this.es, this.en);
  final String es;
  final String en;
}

enum Anime4KMode { off, checking, restore, detail, upscale, noGpu, paused, unavailable }
typedef Anime4KStatus = ({Anime4KMode mode, int? height});
const Anime4KStatus anime4KOff = (mode: Anime4KMode.off, height: null);

enum Anime4KState { off, preparing, waiting, restore, upscale, unavailable }

/// One comparison per player. Never writes the saved preset or opens media.
class Anime4KControl extends ChangeNotifier {
  Anime4KControl({this.blocked, this.blockChanges});

  final bool Function()? blocked;
  final Listenable? blockChanges;
  Anime4KState _state = Anime4KState.preparing;
  Anime4KState get state => _state;
  int? _detailHeight;
  Anime4KStatus get status => (
    mode: switch (state) {
      Anime4KState.off => Anime4KMode.off,
      Anime4KState.waiting || Anime4KState.preparing => Anime4KMode.checking,
      Anime4KState.restore => _detailHeight == null ? Anime4KMode.restore : Anime4KMode.detail,
      Anime4KState.upscale => Anime4KMode.upscale,
      Anime4KState.unavailable => switch (reason) {
        Anime4KNotice.performance => Anime4KMode.paused,
        Anime4KNotice.noGpu => Anime4KMode.noGpu,
        _ => Anime4KMode.unavailable,
      },
    },
    height: rendered?.height ?? _detailHeight,
  );
  VideoSize? _rendered;
  VideoSize? get rendered => _rendered;
  Anime4KNotice? _reason;
  Anime4KNotice? get reason => _reason;
  Future<void> Function()? _switch;
  bool _busy = false;
  bool _disposed = false;
  bool get canToggle =>
      !_disposed && !_busy && _switch != null &&
      _state != Anime4KState.unavailable && _state != Anime4KState.preparing;
  bool get active => state == Anime4KState.upscale || state == Anime4KState.restore;

  void _show(Anime4KState next, [Anime4KNotice? reason, VideoSize? size, int? detailHeight]) {
    if (_disposed || (_state == next && _reason == reason && _rendered == size && _detailHeight == detailHeight)) return;
    _detailHeight = detailHeight;
    _state = next;
    _rendered = size;
    _reason = reason;
    notifyListeners();
  }

  void unavailable(Anime4KNotice reason) {
    _switch = null;
    _show(Anime4KState.unavailable, reason);
  }

  Future<void> toggle() async {
    if (!canToggle) return;
    if (_state == Anime4KState.off && blocked?.call() == true) {
      unavailable(Anime4KNotice.vanguard);
      return;
    }
    final change = _switch!;
    _busy = true;
    _show(Anime4KState.preparing);
    try {
      await change();
    } finally {
      _busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _switch = null;
    super.dispose();
  }
}

Size? _displaySize() => PlatformDispatcher.instance.implicitView?.display.size;

// Both shader WHEN conditions require strictly more than 1.200 in each axis.
VideoSize? _fitOutput(
  VideoSize source,
  VideoParams params,
  Size? display,
  int limit, {
  bool render4K = false,
}) {
  const uhd = Size(3840, 2160);
  if (render4K) display = uhd;
  if (limit <= 1 || display == null || display.isEmpty || !display.isFinite) {
    return null;
  }
  // Keep the original 2x texture cap until both axes can execute a
  // second pass. Round using the same integer dimensions mpv will see.
  final scale =
      limit == 4 &&
          display.width.round() * 5 > source.width * 12 &&
          display.height.round() * 5 > source.height * 12
      ? 4
      : 2;
  // The network retains its own 2x/4x ceiling. In supersampling mode
  // mpv's final scaler fills the remaining distance to the UHD texture.
  final w = render4K ? uhd.width.round() : math.min(source.width * scale, display.width.round());
  final h = render4K ? uhd.height.round() : math.min(source.height * scale, display.height.round());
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
VideoSize? _anime4KInput(VideoParams params) {
  final w = params.dw ?? 0, h = params.dh ?? 0;
  bool fits(int x, int y) =>
      x > 0 && y > 0 && ((x <= 1920 && y <= 1080) || (x <= 1080 && y <= 1920));
  if (!fits(w, h) || !fits(params.w ?? w, params.h ?? h)) return null;
  return params.rotate == 90 || params.rotate == 270
      ? (width: h, height: w)
      : (width: w, height: h);
}

// UI errors must never reject the serialized shader queue. The native player
// awaits that queue on disposal before releasing its playback reservation.
void _deliverNotice(void Function(Anime4KNotice)? callback, Anime4KNotice notice) {
  try {
    callback?.call(notice);
  } catch (error, stack) {
    logger.warning('[Anime4K] Could not display ${notice.name} (${error.runtimeType})',
        null, stack);
  }
}

/// Leave the user's decoder, stream, subtitles and existing shaders alone.
Future<void> attachEpisodeAnime4K(
  NativePlayer native,
  VideoController video,
  EpisodeAnime4K preset, {
  EpisodeVideoDetail detail = EpisodeVideoDetail.standard,
  RestorationSettings settings = const RestorationSettings(),
  AssetBundle? assets,
  Stream<void>? checks,
  Duration textureTimeout = const Duration(seconds: 8),
  VideoOutputStatus? Function(VideoController) readOutput = VideoOutputStatus.read,
  Stopwatch? textureClock,
  Anime4KControl? control,
  Size? Function() displaySize = _displaySize,
  EpisodeViewport? viewport,
  void Function(Anime4KNotice)? onNotice,
}) async {
  if (native.disposed || control?._disposed == true) return;
  if (preset == EpisodeAnime4K.off) {
    // Keep the original fast path until the viewer explicitly tries Anime4K.
    if (control == null) return;
    control._switch = () => attachEpisodeAnime4K(
      native,
      video,
      EpisodeAnime4K.balanced,
      detail: detail,
      settings: settings,
      assets: assets,
      checks: checks,
      textureTimeout: textureTimeout,
      readOutput: readOutput,
      textureClock: textureClock,
      control: control,
      displaySize: displaySize,
      viewport: viewport,
      onNotice: onNotice,
    );
    control._show(Anime4KState.off);
    return;
  }
  try {
    // Wait for media_kit_video to publish the first non-empty texture ID.
    // Requesting 2x during registration can retire a surface still in use.
    // This runs independently of player.open and must not delay startup.
    await video.platform.future;
    if (native.disposed) return;
    await video.waitUntilFirstFrameRendered;
    if (native.disposed || control?._disposed == true) return;
    if (control?.blocked?.call() == true) {
      control?.unavailable(Anime4KNotice.vanguard);
      return;
    }
    final existing = await native.getProperty(_key);
    if (native.disposed) return;
    if (existing.isNotEmpty) {
      control?.unavailable(Anime4KNotice.unavailable);
      _deliverNotice(onNotice, Anime4KNotice.unavailable);
      return;
    }
    final session = _Session(
      native,
      video,
      preset,
      detail,
      settings,
      assets ?? rootBundle,
      displaySize,
      viewport,
      onNotice,
      textureTimeout,
      textureClock ?? Stopwatch(),
      readOutput,
      control,
    );
    native.release.add(session.dispose);
    await session.start(
      checks ?? Stream<void>.periodic(const Duration(seconds: 2)),
    );
  } catch (error) {
    control?.unavailable(Anime4KNotice.unavailable);
    if (!native.disposed) _deliverNotice(onNotice, Anime4KNotice.unavailable);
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
    this.detail,
    this.settings,
    this.assets,
    this.displaySize,
    this.viewport,
    this.onNotice,
    this.textureTimeout,
    this._textureWait,
    this.readOutput,
    this.control,
  );

  final NativePlayer native;
  final VideoController video;
  final EpisodeAnime4K preset;
  final EpisodeVideoDetail detail;
  final RestorationSettings settings;
  late final _filters = EpisodeRestorationFilters(native);
  bool _modelBlocked = false;
  bool _slowModel = false;
  final _inferenceClock = NeuralPlaybackClock();
  final _elapsed = Stopwatch()..start();
  bool _temporalBlocked = false;
  bool _render4KBlocked = false;
  VideoSize? _analyzedInput;
  FrameAssessment? _assessment;
  int _attempts = 0;
  Completer<Uint8List?>? _cancelCapture;
  bool _detailBlocked = false;
  int _missingPasses = 0;
  final AssetBundle assets;
  final Size? Function() displaySize;
  final EpisodeViewport? viewport;
  late final _options = EpisodeMpvOptions(native);
  late EpisodeAnime4K _ceiling = preset;
  Timer? _resize;
  VideoSize? _sampledInput;
  double? _sourceFps;
  bool _timingsUnavailable = false;
  final void Function(Anime4KNotice)? onNotice;
  Anime4KNotice? _lastNotice;
  final _playback = _PlaybackMonitor();
  final _separator = Platform.isWindows ? ';' : ':';
  Directory? _directory;
  final _paths = <String, String>{};
  String? _installed;
  Anime4KPlan? _active;
  // A comparison changes mpv filters, not the size of a confirmed surface.
  // This also avoids waiting for a new frame on a paused Windows player.
  Anime4KPlan? _comparisonSurface;
  // A source can change during a property write and then return to the
  // previous dimensions. Reconcile any partially installed chain as well.
  bool _reconcile = false;
  final Duration textureTimeout;
  final Stopwatch _textureWait;
  final VideoOutputStatus? Function(VideoController) readOutput;
  Timer? _textureDeadline;
  final Anime4KControl? control;
  bool _enabled = true;
  bool _blockedDuringPlayback = false;
  bool _closed = false;
  bool get _stopped => _closed || native.disposed;
  Future<void> _pending = Future.value();
  late final StreamSubscription<VideoParams> _params;
  late final StreamSubscription<void> _checks;

  Future<void> start(Stream<void> checks) {
    if (control != null) {
      control!._switch = () => _schedule(enable: !_enabled);
      control!.blockChanges?.addListener(_guardChanged);
    }
    video.rect.addListener(_syncControl);
    viewport?.onChanged = _viewportChanged;
    viewport?.onCompare = _compare;
    // Both buttons share the player's busy state, guard and texture lifetime.
    viewport?.onQuickCompare = control?.toggle;
    _params = native.stream.videoParams.listen((_) => _schedule());
    _checks = checks.listen((_) => _schedule(check: true));
    return _schedule();
  }

  void _compare() {
    if (!_stopped) unawaited(_schedule());
  }

  void _guardChanged() {
    // The existing background service poll notifies us. Never query Windows
    // for every frame, resize event or playback sample.
    if (_stopped || _blockedDuringPlayback || control?.blocked?.call() != true) {
      return;
    }
    _blockedDuringPlayback = true;
    final cancelled = _cancelCapture;
    if (cancelled != null && !cancelled.isCompleted) cancelled.complete(null);
    unawaited(_schedule());
  }

  void _viewportChanged() {
    // Avoid reallocating native surfaces on every frame of a window drag.
    _resize?.cancel();
    _resize = Timer(const Duration(milliseconds: 240), () {
      _resize = null;
      if (!_stopped) unawaited(_schedule());
    });
  }

  void _detachViewport() {
    _stopTextureWait();
    video.rect.removeListener(_syncControl);
    if (control != null) {
      control!.blockChanges?.removeListener(_guardChanged);
      control!._switch = null;
    }
    if (viewport?.onCompare == _compare) {
      viewport?.onCompare = null;
      viewport?.onQuickCompare = null;
      viewport?.onChanged = null;
      viewport?.comparison.value = null;
    }
    _resize?.cancel();
  }

  Future<String> _read(String key) =>
      native.getProperty(key, waitForInitialization: false);

  void _notify(Anime4KNotice? value) {
    if (_stopped || value == _lastNotice) return;
    _lastNotice = value;
    if (value != null) _deliverNotice(onNotice, value);
  }

  String _textureReport(VideoSize output) {
    final rect = video.rect.value;
    final actual = rect == null ? 'null' : '${rect.width}x${rect.height}';
    return '[Anime4K] texture expected=${output.width}x${output.height} '
        'actual=$actual elapsedMs=${_textureWait.elapsed.inMilliseconds}';
  }

  bool _textureMatches(VideoSize output) {
    final rect = video.rect.value;
    return rect?.width == output.width && rect?.height == output.height;
  }

  void _textureReady(VideoSize output) {
    if (!_textureWait.isRunning) return;
    _stopTextureWait();
    logger.info('${_textureReport(output)} state=ready');
  }

  void _syncControl() {
    final plan = _active;
    if (_stopped || !_enabled || plan == null) return;
    final output = plan.output;
    if (output == null) {
      control?._show(Anime4KState.restore, null, null, plan.enhanced ? plan.input.height : null);
    } else if (_textureMatches(output)) {
      // A quick comparison can finish before the next periodic check.
      _textureReady(output);
      control?._show(Anime4KState.upscale, null, output);
    } else {
      if (!_textureWait.isRunning) _startTextureWait();
      control?._show(Anime4KState.waiting);
    }
  }

  // Serialize manual changes, adaptive quality, sampling and player shutdown.
  Future<void> _schedule({bool check = false, bool? enable}) {
    return _pending = _pending.then((_) async {
      if (_stopped) return;
      try {
        if (_blockedDuringPlayback) {
          await _disable('compatibility mode activated', Anime4KNotice.vanguard);
          return;
        }
        if (enable != null) {
          _enabled = enable;
          if (!enable) {
            await _reset(comparing: true);
            viewport?.setOriginal(true);
            _notify(null);
            control?._show(Anime4KState.off);
            logger.info('[Anime4K] comparison off, original video');
            return;
          }
          viewport?.setOriginal(false);
          logger.info('[Anime4K] comparison on, preset=${_ceiling.name}');
        }
        if (!_enabled) {
          final held = _comparisonSurface;
          if (!check && held != null) {
            final params = native.state.videoParams;
            final size = _anime4KInput(params);
            if (size == null || size != held.input || isHdr(params) ||
                _outputSize(size, params, held.level) != held.output) {
              await _reset();
            }
          }
          return;
        }
        if (!check) await Future<void>.delayed(Duration.zero);
        if (!_stopped) await _update(check);
      } catch (error) {
        if (!_stopped) {
          await _disable('enhancement unavailable (${error.runtimeType})');
        }
      }
    });
  }

  Future<String> _shaderPath(String name, [RestorationPass? pass]) async {
    final values = pass?.constants(name) ?? const <String, String>{};
    final key = values.isEmpty ? name : '${values.values.join('_')}-$name';
    final cached = _paths[key];
    if (cached != null) return cached;
    final data = await assets.load('assets/anime4k/$name');
    final file = File(p.join(_directory!.path, key));
    final bytes = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
    if (values.isEmpty) {
      await file.writeAsBytes(bytes);
    } else {
      await file.writeAsString(configureShader(utf8.decode(bytes), values));
    }
    return _paths[key] = file.path;
  }

  Future<String> _chain(Anime4KPlan plan) async {
    final dir = _directory ??= await Directory.systemTemp.createTemp(
      'sameeri-anime4k-',
    );
    if (dir.path.contains(_separator)) {
      throw const FormatException('Invalid shader path');
    }
    final files = await Future.wait(
      anime4KShaders(plan).map((name) => _shaderPath(name, plan.restoration)),
    );
    return files.join(_separator);
  }

  // mpv accepts the platform path separator but some builds serialize the
  // same ordered list with commas. Only convert our own known separators:
  // commas inside the temporary directory are valid filename characters.
  bool _matchesShaders(String actual, String expected) =>
      actual == expected || actual == expected.replaceAll(_separator, ',');

  Future<double?> _number(String key) async {
    if (_stopped) return null;
    try {
      final value = double.tryParse(await _read(key));
      return value != null && value.isFinite ? value : null;
    } catch (_) {
      return null;
    }
  }

  /// Some libmpv builds expose no render timings at all. Stop querying
  /// those builds and continue to use the independent real playback signals.
  Future<double?> _gpuLoad(
    double? fps,
    PlayerState state,
    Anime4KPlan plan,
  ) async {
    if (_timingsUnavailable ||
        fps == null ||
        !state.playing ||
        state.buffering ||
        state.completed ||
        state.position <= Duration.zero) {
      _missingPasses = 0;
      return null;
    }
    // MPV_FORMAT_STRING serializes a node as JSON. Query once, as each
    // per-pass property call would ask the VO to rebuild the entire report.
    try {
      final raw = await _read('vo-passes');
      if (raw.isEmpty || raw.length > 262144) {
        _timingsUnavailable = true;
        return null;
      }
      final report = jsonDecode(raw);
      final passes = report is Map ? report['fresh'] : null;
      if (passes is! List || passes.length > 64) {
        _timingsUnavailable = true;
        return null;
      }
      if (plan.enhanced) {
        final names = passes
            .whereType<Map<Object?, Object?>>()
            .map((p) => p['desc'])
            .whereType<String>();
        // Some drivers only expose timings, without names. Ignore those.
        _missingPasses =
            names.isNotEmpty && !plan.matchesPasses(names.join(' '))
            ? _missingPasses + 1
            : 0;
      }
      var totalNs = 0.0;
      for (final pass in passes) {
        final avg = pass is Map ? pass['avg'] : null;
        if (avg is! num || !avg.isFinite || avg < 0) return null;
        totalNs += avg;
      }
      return totalNs > 0 ? totalNs * fps * state.rate / 1e9 : null;
    } catch (_) {
      _timingsUnavailable = true;
      return null;
    }
  }

  VideoTrack _track(VideoParams params) {
    final current = native.state.track.video;
    if (current.id != 'auto') return current;
    final matches = native.state.tracks.video.where(
      (t) =>
          t.id != 'auto' &&
          t.id != 'no' &&
          t.w == (params.w ?? params.dw) &&
          t.h == (params.h ?? params.dh),
    );
    return matches.length == 1 ? matches.first : current;
  }

  bool _stale(VideoParams params) =>
      _stopped || _blockedDuringPlayback || native.state.videoParams != params;

  VideoSize? _outputSize(VideoSize size, VideoParams params, EpisodeAnime4K level) {
    final display = displaySize();
    final bounds = viewport?.bounds(
      Size(size.width.toDouble(), size.height.toDouble()),
      display,
    ) ?? display;
    final limit = level.scaleLimit(size, settings);
    return _fitOutput(
      size, params, bounds,
      preset == EpisodeAnime4K.custom ? math.min(settings.maxScale, limit) : limit,
      render4K: settings.render4K && !_render4KBlocked,
    );
  }

  // At most one accepted sample per source. Ignore a black opening
  // frame, invalid stride, unavailable readback or a GPU-only decoder.
  Future<void> _assess(VideoSize size) async {
    if (_assessment != null || _attempts >= 3 || _installed != null) return;
    _attempts++;
    // NativePlayer.dispose holds its player lock while calling release hooks.
    // If a synchronized screenshot is queued behind that lock, do not wait
    // for it from our own release hook. The native player checks disposed
    // before issuing the command when the lock eventually becomes available.
    final cancelled = _cancelCapture = Completer<Uint8List?>();
    try {
      final pixels = await Future.any([
        native.screenshot(format: null),
        cancelled.future,
      ]).timeout(const Duration(seconds: 2), onTimeout: () => null);
      if (_stopped || pixels == null) {
        _attempts = 3;
        return;
      }
      _assessment = await compute(assessFrame, (
        bgr: pixels,
        width: size.width,
        height: size.height,
      ));
    } catch (_) {
      _attempts = 3;
    } finally {
      _cancelCapture = null;
    }
  }

  // The same player can open another server, even with identical dimensions.
  // Retire the old filters once, but keep the existing serialized checks.
  Future<void> _waitForAcceleration({required bool notify}) async {
    final hadPlan = _active != null || _comparisonSurface != null || _reconcile;
    if (hadPlan) {
      logger.info('[Anime4K] Waiting for video acceleration, using original video.');
      await _reset();
    }
    if (_stopped || _blockedDuringPlayback) return;
    _analyzedInput = null;
    viewport?.comparison.value = null;
    control?._show(Anime4KState.unavailable, Anime4KNotice.noGpu);
    if (notify || hadPlan) _notify(Anime4KNotice.noGpu);
  }

  Future<void> _update(bool check) async {
    final params = native.state.videoParams;
    // stop() and open() publish empty parameters. Do not resize a surface
    // while the preceding Windows texture is retiring.
    if ((params.dw ?? 0) <= 0 || (params.dh ?? 0) <= 0) {
      control?._show(Anime4KState.preparing);
      _stopTextureWait();
      _sampledInput = null;
      _analyzedInput = null;
      _playback.reset();
      _inferenceClock.reset();
      if (!_stopped) {
        await _filters.clear();
        if (_active?.restoration != null) _reconcile = true;
      }
      return;
    }
    final size = _anime4KInput(params);
    if (size != _analyzedInput) {
      _analyzedInput = size;
      _assessment = null;
      _attempts = 0;
    }
    if (size == null || isHdr(params)) {
      _analyzedInput = null;
      viewport?.comparison.value = null;
      await _reset();
      control?._show(Anime4KState.unavailable, Anime4KNotice.unavailable);
      _notify(Anime4KNotice.unavailable);
      return;
    }
    if (viewport?.showingOriginal == true) {
      if (_active != null || _reconcile) await _reset();
      return;
    }
    // A drag can keep resetting the viewport debounce. Enforce the deadline
    // of the actual request before considering a different target or reading
    // filter statistics. A new source still gets its own grace period.
    final requested = _active?.output;
    if (check &&
        requested != null &&
        size == _active?.input &&
        _textureWait.isRunning &&
        _textureWait.elapsed >= textureTimeout &&
        !_textureMatches(requested)) {
      logger.warning('${_textureReport(requested)} state=timeout');
      return _disable('requested texture unavailable');
    }
    if (viewport?.ready == false) return;
    // An accelerated decoder can still feed a software renderer after
    // ANGLE or EGL initialization failed. No shaders on an unverified output.
    final renderer = readOutput(video);
    if (renderer == null) {
      return _waitForAcceleration(notify: true);
    }
    // mpv can briefly have no current decoder while replacing a track.
    final decoder = await _read('hwdec-current').catchError((_) => '');
    if (_stale(params)) return;
    if (decoder.isEmpty || decoder == 'no' || decoder == 'none') {
      return _waitForAcceleration(notify: check);
    }

    final track = _track(params);
    bool validFps(double? fps) => fps != null && fps >= 1 && fps <= 240;
    if (_sampledInput != size ||
        (check &&
            _ceiling.specialized &&
            !validFps(_sourceFps) &&
            !validFps(track.fps))) {
      _sampledInput = size;
      _sourceFps = await _number('container-fps');
      if (_stale(params)) return;
    }
    final reported = validFps(track.fps) ? track.fps : _sourceFps;
    final fps = validFps(reported) ? reported : null;
    final level = _ceiling
        .limitFor(fps, native.state.rate)
        .forSource(size, params);
    if (level.specialized &&
        (level != EpisodeAnime4K.custom || settings.automatic)) {
      if (_attempts == 0 && _installed != null) {
        // HLS may switch between two resolutions, or publish its FPS late.
        // Do not measure the last rendition through its own color correction.
        await _reset();
        if (_stale(params)) return;
      }
      await _assess(size);
      if (_stale(params) || viewport?.showingOriginal == true) return;
      // Give an initial fade one more interval. Playback continues in the
      // meantime. Never calibrate on a frame already processed by our shaders.
      if (_assessment == null &&
          _attempts == 1 &&
          _active == null &&
          native.state.playing) {
        return;
      }
    }
    final output = _outputSize(size, params, level);
    final plan = planAnime4K(
      input: size,
      output: output,
      params: params,
      level: level,
      compressed: likelyCompressed(params, track, fps),
      settings: settings,
      customControls: preset == EpisodeAnime4K.custom,
      assessment: _assessment,
      allowModel: !_modelBlocked && supportsRemaster(params, size, decoder),
      allowTemporal: !_temporalBlocked && decoder.endsWith('-copy'),
      detail: _detailBlocked || preset.specialized
          ? EpisodeVideoDetail.standard
          : detail,
      effectiveFps: fps == null ? null : fps * native.state.rate,
    );
    // The periodic checker can run in the middle of a resize. Only use
    // settled bounds, but never postpone a source/format transition.
    if (_resize != null &&
        _active?.input == size &&
        _active?.output != plan.output &&
        _active?.level == level) {
      return;
    }
    if (plan != _active || _reconcile) return _apply(plan, params);
    _syncControl();
    if (!check) return;

    if (_playback.framesStalled(native.state, renderer)) {
      return _disable('video frames stalled', Anime4KNotice.performance);
    }
    if (native.state.playing &&
        !native.state.buffering &&
        !await _filters.producingFrames(plan)) {
      return _withoutFilter(plan);
    }
    if (output != null) {
      if (!_textureMatches(output)) {
        // A surface may also be replaced after an earlier successful check.
        if (!_textureWait.isRunning) _startTextureWait();
        // A DXGI budget refusal can keep a smaller output alive, but it
        // must never renew the deadline or hide a frozen video stream.
        final state = renderer.budgetLimited ? 'deferred' : 'waiting';
        logger.info('${_textureReport(output)} state=$state');
        return;
      } else {
        _textureReady(output);
      }
    }
    final count = (await _number('frame-drop-count'))?.toInt();
    final sync = await _number('avsync');
    final load = await _gpuLoad(fps, native.state, plan);
    if (_stale(params)) return;
    final cadence = (fps ?? 0) * native.state.rate;
    viewport?.reportPerformance(
      load != null && cadence > 0 ? load * 1000 / cadence : null,
      count != null && count >= 0 ? count : null,
    );
    final reason = _playback.sample(native.state, count, sync, load);
    if (plan.restoration?.model != null &&
        (reason != null || _inferenceClock.behind(native.state, _elapsed.elapsed))) {
      _slowModel = true;
      logger.info('[Anime4K] ${reason ?? 'slow inference'}, switching to shaders');
      return _withoutFilter(plan);
    }
    if (reason == null) {
      if (_missingPasses >= 2) return _withoutDetail('missing render pass');
      return;
    }
    if (level != EpisodeAnime4K.light &&
        (reason == _PlaybackMonitor.drops ||
            reason == _PlaybackMonitor.budget)) {
      if (settings.render4K && !_render4KBlocked && output != null) {
        _render4KBlocked = true;
        if (_outputSize(size, params, level) != output) {
          logger.info('[Anime4K] $reason, returning to viewport resolution');
          await _update(false);
          if (!_stopped) _notify(Anime4KNotice.reduced);
          return;
        }
      }
      if (plan.enhanced) {
        // Avoid swapping one large CNN for another after a measured overload.
        if (plan.artCnn) _ceiling = EpisodeAnime4K.balanced;
        return _withoutDetail(reason);
      }
      // A measured overload lowers the session ceiling, never the setting.
      // Skip levels that would repeat the same CNN at this resolution.
      _ceiling = level.lower;
      if (_ceiling == EpisodeAnime4K.high &&
          (plan.content == Anime4KContent.denoise ||
              (output == null && plan.content == Anime4KContent.soft))) {
        _ceiling = EpisodeAnime4K.balanced;
      }
      if (_ceiling == EpisodeAnime4K.balanced && output == null) {
        _ceiling = EpisodeAnime4K.light;
      }
      logger.info('[Anime4K] $reason, limiting to ${_ceiling.name}');
      await _update(false);
      if (!_stopped) _notify(Anime4KNotice.reduced);
      return;
    }
    await _disable(reason, Anime4KNotice.performance);
  }

  Future<void> _withoutFilter(Anime4KPlan plan) async {
    if (_stopped) return;
    final model = plan.restoration?.model != null;
    if (model) {
      _modelBlocked = true;
    } else {
      _temporalBlocked = true;
    }
    await _filters.clear();
    await _update(false);
    if (!model) _notify(Anime4KNotice.temporalFallback);
  }

  Future<void> _withoutDetail(String reason) async {
    if (_ceiling.specialized) _ceiling = EpisodeAnime4K.high;
    _detailBlocked = true;
    _missingPasses = 0;
    logger.info('[Anime4K] $reason, dropping optional filters');
    await _update(false);
    if (!_stopped) _notify(Anime4KNotice.reduced);
  }

  void _stopTextureWait() {
    _textureDeadline?.cancel();
    _textureDeadline = null;
    _textureWait.stop();
  }

  void _startTextureWait() {
    if (_stopped) return;
    _stopTextureWait();
    _textureWait
      ..reset()
      ..start();
    // A periodic sample can miss the deadline, especially on a paused
    // stream. Queue this check on the same chain as size and source changes.
    _textureDeadline = Timer(textureTimeout, () {
      if (!_stopped && _textureWait.isRunning) unawaited(_schedule(check: true));
    });
  }

  Future<void> _apply(Anime4KPlan plan, VideoParams params) async {
    final previous = _active;
    final surface = previous ?? _comparisonSurface;
    final output = plan.output;
    final String chain;
    try {
      chain = await _chain(plan);
    } catch (_) {
      if (!plan.enhanced || _stopped) rethrow;
      return _withoutDetail('optional shader unavailable');
    }
    if (_stale(params)) return;
    if (chain.isEmpty && !plan.deband && plan.restoration?.temporal != true) {
      if (_active != null || _comparisonSurface != null || _reconcile) await _reset();
      viewport?.comparison.value = null;
      control?._show(Anime4KState.unavailable, Anime4KNotice.unavailable);
      return;
    }
    final current = await _read(_key);
    if (_stale(params)) return;
    if (!_matchesShaders(current, _installed ?? '')) {
      return _disable('existing shader chain');
    }
    // An asynchronous filter write can finish after the stream changed.
    // Reconcile it even if the new source returns to the previous plan.
    final interrupted = _reconcile;
    _reconcile = true;
    if (!await _filters.apply(
      plan,
      params,
      () => _shaderPath('Remaster.vpy'),
    )) {
      if (plan.restoration?.model != null ||
          plan.restoration?.temporal == true) {
        return _withoutFilter(plan);
      }
      return _disable('could not restore video filters');
    }
    if (_stale(params)) return;
    final refreshOptions =
        interrupted ||
        previous?.twice != plan.twice ||
        previous?.level != plan.level ||
        previous?.restoration?.mode != plan.restoration?.mode ||
        previous?.content != plan.content ||
        previous?.deband != plan.deband ||
        previous?.finish != plan.finish;
    if (chain != _installed) {
      try {
        await native.setProperty(_key, chain, waitForInitialization: false);
      } catch (_) {
        if (!plan.enhanced || _stopped) rethrow;
        return _withoutDetail('shader list unavailable');
      }
      if (_stopped) return;
      final previousChain = _installed;
      _installed = chain;
      if (!_matchesShaders(await _read(_key), chain)) {
        // The setter can silently reject a filter list and keep the old one.
        _installed = previousChain;
        if (plan.enhanced) return _withoutDetail('shader list rejected');
        return _disable('shader list rejected');
      }
    }
    if (_stale(params)) return;
    if (refreshOptions) {
      await _options.apply(anime4KOptions(plan));
    }
    if (_stale(params)) return;
    _missingPasses = 0;
    _active = plan;
    _comparisonSurface = null;
    _reconcile = false;
    _playback.reset();
    _inferenceClock.reset();
    if (output != surface?.output || plan.input != surface?.input) {
      _stopTextureWait();
      if (output != null) {
        // media_kit_video caches our explicit size even when a source
        // change sends the plugin new dimensions. Invalidate on collision.
        if (surface?.output == output) {
          await video.setSize();
          if (_stale(params)) return;
        }
        await video.setSize(width: output.width, height: output.height);
        // Checks queued behind setSize must not consume the grace period.
        _startTextureWait();
      } else if (surface?.output != null) {
        await video.setSize();
      }
    } else if (previous == null && output != null) {
      _startTextureWait();
    }
    if (_stale(params)) return;
    final model = plan.restoration?.model;
    final effect = switch (model) {
      RemasterModel.animeVideoV2 => 'Real-ESRGAN XS',
      RemasterModel.animeVideoV3 => 'Real-ESRGAN V3',
      RemasterModel.cugan => 'Real-CUGAN',
      _ => plan.artCnn ? 'ArtCNN' : 'Anime4K',
    };
    viewport?.setEffect(
      output == null ? effect : '$effect ${plan.neuralScale}×',
    );
    _notify(
      plan.level == EpisodeAnime4K.remaster && output != null && model == null
          ? (_slowModel ? Anime4KNotice.slowModel : Anime4KNotice.modelFallback)
          : plan.level.upscale &&
                output == null &&
                (preset != EpisodeAnime4K.custom || settings.maxScale > 1)
          ? Anime4KNotice.restoreOnly
          : null,
    );
    final target = output ?? plan.input;
    logger.info(
      '[Anime4K] ${plan.level.name}/${plan.artCnn ? 'ArtCNN' : plan.content.name} '
      'cfl=${plan.cfl} finish=${plan.finish.name} factor=${plan.neuralScale} '
      'temporal=${plan.restoration?.temporal} model=${model?.name} '
      'mode=${plan.restoration?.mode?.name} '
      '${plan.input.width}x${plan.input.height} -> ${target.width}x${target.height}',
    );
    _syncControl();
  }

  Future<void> _reset({bool comparing = false}) async {
    if (_stopped) return;
    final previous = _active ?? _comparisonSurface;
    _comparisonSurface = null;
    _active = null;
    _stopTextureWait();
    _missingPasses = 0;
    _reconcile = false;
    _sampledInput = null;
    _playback.reset();
    try {
      await _filters.clear();
      final installed = _installed;
      if (installed != null &&
          _matchesShaders(await _read(_key), installed) &&
          !_stopped) {
        await native.setProperty(_key, '', waitForInitialization: false);
        if (comparing && !_stopped && (await _read(_key)).isNotEmpty) {
          throw StateError('Could not remove Anime4K shaders');
        }
      }
    } finally {
      _installed = null;
      await _options.restore();
      final output = previous?.output;
      if (output != null && !_stopped &&
          (native.state.videoParams.dw ?? 0) > 0 &&
          (native.state.videoParams.dh ?? 0) > 0) {
        final rect = video.rect.value;
        if (comparing && rect?.width == output.width &&
            rect?.height == output.height) {
          _comparisonSurface = previous;
        } else {
          await video.setSize();
        }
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
    control?.unavailable(notice);
    _closed = true;
    _detachViewport();
    await _checks.cancel();
    await _params.cancel();
  }

  Future<void> dispose() async {
    _closed = true;
    final cancelled = _cancelCapture;
    if (cancelled != null && !cancelled.isCompleted) cancelled.complete(null);
    _detachViewport();
    await _params.cancel();
    await _checks.cancel();
    await _pending;
    if (!native.disposed) {
      await _filters.clear();
      await _options.restore();
    }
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
  static const drops = 'sustained frame drops';
  static const budget = 'render budget exceeded';
  VideoOutputStatus? _lastOutput;
  Duration? _framePosition;
  int _frozenFrames = 0;
  int? _previous;
  Duration? _position;
  int _drops = 0, _stalls = 0, _drift = 0, _overBudget = 0;

  bool framesStalled(PlayerState state, VideoOutputStatus output) {
    final lifecycle = SchedulerBinding.instance.lifecycleState;
    if (!state.playing || state.buffering || state.completed ||
        state.rate <= 0 || state.position <= Duration.zero ||
        lifecycle == AppLifecycleState.hidden || lifecycle == AppLifecycleState.paused) {
      _lastOutput = null;
      _framePosition = null;
      _frozenFrames = 0;
      return false;
    }
    final previous = _lastOutput;
    final last = _framePosition;
    _lastOutput = output;
    _framePosition = state.position;
    final elapsed = last == null ? 0 : (state.position - last).inMilliseconds;
    // Require two normal playback intervals. Redraws, seeks, a new texture
    // and checks already queued behind a slow operation do not qualify.
    final frozen = previous?.id == output.id &&
        previous?.delivered == output.delivered &&
        elapsed >= 1000 * state.rate && elapsed <= 3000 * state.rate;
    _frozenFrames = frozen ? _frozenFrames + 1 : 0;
    return _frozenFrames >= 2;
  }

  void reset() {
    _lastOutput = null;
    _framePosition = null;
    _frozenFrames = 0;
    _previous = null;
    _position = null;
    _drops = _stalls = _drift = _overBudget = 0;
  }

  String? sample(PlayerState state, int? count, double? sync, double? load) {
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
      _drops = _stalls = _drift = _overBudget = 0;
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
    _overBudget = load != null && load > .70 && elapsed >= 1000 * state.rate
        ? _overBudget + 1
        : 0;
    if (_stalls >= 2) return 'playback clock stalled';
    if (_drift >= 2) return 'sustained audio/video desync';
    if (_drops >= 2) return drops;
    if (_overBudget >= 2) return budget;
    return null;
  }
}
