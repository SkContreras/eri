import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show PlatformDispatcher, Size;

import 'package:flutter/foundation.dart' show compute;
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
  reduced(
    'Anime4K · Calidad ajustada para mantener la fluidez',
    'Anime4K · Quality adjusted for smoother playback',
  ),
  modelFallback(
    'Remaster IA no disponible · Se usa Anime4K',
    'AI remaster unavailable · Using Anime4K',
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

Size? _displaySize() => PlatformDispatcher.instance.implicitView?.display.size;

// Both shader WHEN conditions require strictly more than 1.200 in each axis.
VideoSize? _fitOutput(
  VideoSize source,
  VideoParams params,
  Size? display,
  int limit,
) {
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
  final w = math.min(source.width * scale, display.width.round());
  final h = math.min(source.height * scale, display.height.round());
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

/// Leave the user's decoder, stream, subtitles and existing shaders alone.
Future<void> attachEpisodeAnime4K(
  NativePlayer native,
  VideoController video,
  EpisodeAnime4K preset, {
  EpisodeVideoDetail detail = EpisodeVideoDetail.standard,
  RestorationSettings settings = const RestorationSettings(),
  AssetBundle? assets,
  Stream<void>? checks,
  Size? Function() displaySize = _displaySize,
  EpisodeViewport? viewport,
  void Function(Anime4KNotice)? onNotice,
}) async {
  if (preset == EpisodeAnime4K.off || native.disposed) return;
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
      onNotice?.call(Anime4KNotice.unavailable);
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
    );
    native.release.add(session.dispose);
    await session.start(
      checks ?? Stream<void>.periodic(const Duration(seconds: 2)),
    );
  } catch (error) {
    if (!native.disposed) onNotice?.call(Anime4KNotice.unavailable);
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
  );

  final NativePlayer native;
  final VideoController video;
  final EpisodeAnime4K preset;
  final EpisodeVideoDetail detail;
  final RestorationSettings settings;
  late final _filters = EpisodeRestorationFilters(native);
  bool _modelBlocked = false;
  bool _temporalBlocked = false;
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
  // A source can change during a property write and then return to the
  // previous dimensions. Reconcile any partially installed chain as well.
  bool _reconcile = false;
  bool _waitingForTexture = false;
  bool _closed = false;
  bool get _stopped => _closed || native.disposed;
  Future<void> _pending = Future.value();
  late final StreamSubscription<VideoParams> _params;
  late final StreamSubscription<void> _checks;

  Future<void> start(Stream<void> checks) {
    viewport?.onChanged = _viewportChanged;
    viewport?.onCompare = _compare;
    _params = native.stream.videoParams.listen((_) => _schedule());
    _checks = checks.listen((_) => _schedule(check: true));
    return _schedule();
  }

  void _compare() {
    if (!_stopped) unawaited(_schedule());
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
    if (viewport?.onCompare == _compare) {
      viewport?.onCompare = null;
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
      _stopped || native.state.videoParams != params;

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

  Future<void> _update(bool check) async {
    final params = native.state.videoParams;
    // stop() and open() publish empty parameters. Do not resize a surface
    // while the preceding Windows texture is retiring.
    if ((params.dw ?? 0) <= 0 || (params.dh ?? 0) <= 0) {
      _sampledInput = null;
      _analyzedInput = null;
      _playback.reset();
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
      _notify(Anime4KNotice.unavailable);
      return;
    }
    if (viewport?.showingOriginal == true) {
      if (_active != null || _reconcile) await _reset();
      return;
    }
    if (viewport?.ready == false) return;
    final decoder = await _read('hwdec-current');
    if (_stale(params)) return;
    if (decoder.isEmpty || decoder == 'no' || decoder == 'none') {
      if (_active != null) {
        return _disable('lost hardware acceleration', Anime4KNotice.noGpu);
      }
      if (check) _notify(Anime4KNotice.noGpu);
      return;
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
    final display = displaySize();
    final bounds =
        viewport?.bounds(
          Size(size.width.toDouble(), size.height.toDouble()),
          display,
        ) ??
        display;
    final output = _fitOutput(
      size,
      params,
      bounds,
      preset == EpisodeAnime4K.custom
          ? math.min(settings.maxScale, level.scaleLimit(size, settings))
          : level.scaleLimit(size, settings),
    );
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
    if (!check) return;

    if (native.state.playing &&
        !native.state.buffering &&
        !await _filters.producingFrames(plan)) {
      return _withoutFilter(plan);
    }
    final rect = video.rect.value;
    if (output != null &&
        (rect?.width != output.width || rect?.height != output.height)) {
      if (_waitingForTexture) {
        _waitingForTexture = false;
        return;
      }
      return _disable('requested texture unavailable');
    }
    _waitingForTexture = false;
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
    if (reason == null) {
      if (_missingPasses >= 2) return _withoutDetail('missing render pass');
      return;
    }
    if (level != EpisodeAnime4K.light &&
        (reason == _PlaybackMonitor.drops ||
            reason == _PlaybackMonitor.budget)) {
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
    _notify(
      model ? Anime4KNotice.modelFallback : Anime4KNotice.temporalFallback,
    );
  }

  Future<void> _withoutDetail(String reason) async {
    if (_ceiling.specialized) _ceiling = EpisodeAnime4K.high;
    _detailBlocked = true;
    _missingPasses = 0;
    logger.info('[Anime4K] $reason, dropping optional filters');
    await _update(false);
    if (!_stopped) _notify(Anime4KNotice.reduced);
  }

  Future<void> _apply(Anime4KPlan plan, VideoParams params) async {
    final previous = _active;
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
      if (_active != null || _reconcile) await _reset();
      viewport?.comparison.value = null;
      return;
    }
    final current = await _read(_key);
    if (_stale(params)) return;
    if (current != (_installed ?? '')) {
      return _disable('existing shader chain');
    }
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
        _reconcile ||
        previous?.twice != plan.twice ||
        previous?.level != plan.level ||
        previous?.content != plan.content ||
        previous?.deband != plan.deband ||
        previous?.finish != plan.finish;
    _reconcile = true;
    if (chain != _installed) {
      try {
        await native.setProperty(_key, chain, waitForInitialization: false);
      } catch (_) {
        if (!plan.enhanced || _stopped) rethrow;
        return _withoutDetail('shader list unavailable');
      }
      if (_stopped) return;
      _installed = chain;
      if (await _read(_key) != chain) {
        // The setter can silently reject a filter list and keep the old one.
        _installed = current.isEmpty ? null : current;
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
    _reconcile = false;
    _playback.reset();
    if (output != previous?.output || plan.input != previous?.input) {
      _waitingForTexture = output != null;
      if (output != null) {
        // media_kit_video caches our explicit size even when a source
        // change sends the plugin new dimensions. Invalidate on collision.
        if (previous?.output == output) {
          await video.setSize();
          if (_stale(params)) return;
        }
        await video.setSize(width: output.width, height: output.height);
      } else if (previous?.output != null) {
        await video.setSize();
      }
    }
    if (_stale(params)) return;
    final model = plan.restoration?.model;
    final effect = switch (model) {
      RemasterModel.animeVideoV3 => 'Real-ESRGAN',
      RemasterModel.cugan => 'Real-CUGAN',
      _ => plan.artCnn ? 'ArtCNN' : 'Anime4K',
    };
    viewport?.setEffect(
      output == null ? effect : '$effect ${plan.neuralScale}×',
    );
    _notify(
      plan.level == EpisodeAnime4K.remaster && output != null && model == null
          ? Anime4KNotice.modelFallback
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
      '${plan.input.width}x${plan.input.height} -> ${target.width}x${target.height}',
    );
  }

  Future<void> _reset() async {
    if (_stopped) return;
    final previous = _active;
    _active = null;
    _missingPasses = 0;
    _reconcile = false;
    _sampledInput = null;
    _playback.reset();
    try {
      await _filters.clear();
      if (_installed != null && await _read(_key) == _installed && !_stopped) {
        await native.setProperty(_key, '', waitForInitialization: false);
      }
    } finally {
      _installed = null;
      await _options.restore();
      if (previous?.output != null &&
          !_stopped &&
          (native.state.videoParams.dw ?? 0) > 0 &&
          (native.state.videoParams.dh ?? 0) > 0) {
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
  int? _previous;
  Duration? _position;
  int _drops = 0, _stalls = 0, _drift = 0, _overBudget = 0;

  void reset() {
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
