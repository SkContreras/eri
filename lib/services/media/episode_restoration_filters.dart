import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:jiruhub/edition.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;

import 'episode_anime4k_policy.dart';
import 'restoration_settings.dart';

// mpv opens VSScript.dll by name. Load our private copy by absolute path
// before creating the filter, without editing PATH or registering Python.
// Keep the library loaded until the process exits (mpv owns worker threads).
DynamicLibrary? _vsscript;

void loadLocalVSScript(Directory runtime) {
  if (!Platform.isWindows || isStoreEdition || _vsscript != null) return;
  final dll = File(
    p.join(runtime.path, 'Lib', 'site-packages', 'vapoursynth', 'vsscript.dll'),
  );
  if (dll.existsSync()) _vsscript = DynamicLibrary.open(dll.absolute.path);
}

/// Only copy-back exposes CPU frames without changing the player's decoder.
/// Neural scaling also requires a known SDR matrix and bounded input area.
bool supportsRemaster(VideoParams p, VideoSize size, String decoder) =>
    !isStoreEdition &&
    decoder.endsWith('-copy') &&
    size.width <= 1280 &&
    size.height <= 720 &&
    size.width.isEven &&
    size.height.isEven &&
    const {'bt.601', 'bt.709', 'smpte-170m'}.contains(p.colormatrix) &&
    const {'limited', 'full'}.contains(p.colorlevels) &&
    !isHdr(p);

/// A small symmetric window. FFmpeg stops accumulating pixels as soon as
/// the change across frames exceeds its local or cumulative threshold.
const temporalFilter =
    'atadenoise=0a=0.015:0b=0.030:1a=0.02:1b=0.04:'
    '2a=0.02:2b=0.04:s=5:a=s';

/// Slow inference can also slow mpv's playback clock without incrementing
/// frame-drop-count. Measure only sustained, unbuffered playback.
class NeuralPlaybackClock {
  Duration? _position;
  Duration _last = Duration.zero;
  int _slow = 0;
  double? _rate;

  void reset() {
    _position = null;
    _slow = 0;
  }

  bool behind(PlayerState state, Duration now) {
    if (!state.playing ||
        state.buffering ||
        state.completed ||
        state.rate <= 0 ||
        state.position <= Duration.zero) {
      reset();
      return false;
    }
    final elapsed = (now - _last).inMilliseconds;
    final previous = _position;
    if (previous != null && _rate == state.rate && elapsed < 1500) return false;
    final sameRate = state.rate == _rate;
    _position = state.position;
    _last = now;
    _rate = state.rate;
    final progress = previous == null
        ? -1
        : (state.position - previous).inMilliseconds;
    _slow =
        sameRate &&
            elapsed <= 5000 &&
            progress >= 0 &&
            progress < elapsed * state.rate * .75
        ? _slow + 1
        : 0;
    return _slow >= 2;
  }
}

class EpisodeRestorationFilters {
  EpisodeRestorationFilters(this.native);

  final NativePlayer native;
  static const _label = '@sameeri-restoration';
  String? _installed;
  int _misses = 0;

  Future<String> _current() =>
      native.getProperty('vf', waitForInitialization: false);

  Future<void> _command(String op, String argument) =>
      native.command(['vf', op, argument], waitForInitialization: false);

  Future<bool> apply(
    Anime4KPlan plan,
    VideoParams params,
    Future<String> Function() script,
  ) async {
    final pass = plan.restoration;
    final model = pass?.model;
    String? filter;
    try {
      if (model != null) {
        if (isStoreEdition || model == RemasterModel.auto) return false;
        loadLocalVSScript(
          Directory(
            p.join(p.dirname(Platform.resolvedExecutable), 'restoration'),
          ),
        );
        final path = await script();
        final matrix = params.colormatrix == 'bt.709' ? '709' : '170m';
        // mpv's length-delimited option string also handles Windows drive
        // letters, spaces, non-ASCII, brackets and commas in the temp path.
        final file = '%${utf8.encode(path).length}%$path';
        final mode = pass!.mode!;
        // Keep two requests in flight. mpv multiplies this window by
        // concurrent-frames, so there is no need for an unbounded queue.
        final buffer = mode == RemasterMode.performance ? 4 : 5;
        filter =
            'vapoursynth=file=$file:buffered-frames=$buffer:concurrent-frames=2:'
            'user-data=${model.name}-${plan.neuralScale}-$matrix-${params.colorlevels}-${mode.name}';
      } else if (pass?.temporal == true) {
        filter = temporalFilter;
      }
      if (filter == _installed &&
          (filter == null || (await _current()).startsWith('$_label:'))) {
        return true;
      }
      await clear();
      // Avoid sampling or processing a graph owned by somebody else.
      if (filter == null) return true;
      if (native.disposed || (await _current()).isNotEmpty) return false;
      _installed = filter;
      await _command('add', '$_label:$filter');
      if (!native.disposed && (await _current()).startsWith('$_label:')) {
        return true;
      }
    } catch (_) {
      // Both filters are optional in libmpv builds.
    }
    await clear();
    return false;
  }

  /// A missing VS runtime, plugin or model can fail *after* a successful
  /// vf add. mpv keeps the label on a failed filter. Check its real output.
  Future<bool> producingFrames(Anime4KPlan plan) async {
    final pass = plan.restoration;
    if (pass?.model == null && pass?.temporal != true) return true;
    if (_installed == null) return false;
    try {
      // mpv can remove a filter independently of its video dimensions.
      // A temporal filter has the same width and height as the original.
      if (!(await _current()).startsWith('$_label:')) return ++_misses < 2;
      if (pass?.model == null) {
        _misses = 0;
        return true;
      }
      Future<int?> dimension(String axis) async => int.tryParse(
        await native.getProperty(
          'video-out-params/$axis',
          waitForInitialization: false,
        ),
      );
      if (await dimension('w') == plan.input.width * plan.neuralScale &&
          await dimension('h') == plan.input.height * plan.neuralScale) {
        _misses = 0;
        return true;
      }
    } catch (_) {
      // Allow one check for asynchronous graph initialization.
    }
    return ++_misses < 2;
  }

  Future<void> clear() async {
    if (_installed == null) return;
    _misses = 0;
    if (!native.disposed) {
      final current = await _current();
      if (current.startsWith('$_label:') || current.contains(',$_label:')) {
        await _command('remove', _label);
      }
    }
    _installed = null;
  }
}
