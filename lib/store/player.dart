import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jiruhub/data/services/episode_progress.dart';
import 'package:jiruhub/services/media/episode_render_mode.dart';
import 'package:jiruhub/services/media/playback_shutdown.dart';
import 'package:jiruhub/store/dialogs.dart';
import 'package:jiruhub/store/library.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

/// Store uses its own plugin and a stock runner. Ask that plugin for the
/// adapter Flutter selected, without probing a second device on another GPU.
Future<({bool hardware, String? hwdec})> storeRenderConfiguration({
  required bool isWindows,
  required bool isLinux,
}) async {
  bool? hardware;
  if (isWindows) {
    const channel = MethodChannel('com.alexmercerind/media_kit_video');
    try {
      hardware = await channel.invokeMethod<bool>('Sameeri.HasHardwareAdapter');
    } on MissingPluginException {
      hardware = false;
    } on PlatformException {
      hardware = false;
    }
  }
  return EpisodeRenderMode.auto.desktopConfiguration(
    isLinux: isLinux,
    windowsHasHardware: hardware,
  );
}

const localConfiguration = PlayerConfiguration(
  title: 'Eri',
  protocolWhitelist: ['file'],
  libass: true,
);

/// mpv may report errors while trying an audio output or hardware decoder,
/// then successfully switch to another device. A decoded frame wins over
/// these diagnostics. Only definite file failures abort the opening early.
final _fileFailure = RegExp(
  r'no such file or directory|failed to open file|unrecognized file format|no video or audio streams',
  caseSensitive: false,
);

bool localFileFailure(String message) => _fileFailure.hasMatch(message);

Future<void> configureLocalPlayer(Player player) async {
  final native = player.platform as NativePlayer;
  // Only embedded tracks. Do not discover adjacent files, scripts or URLs.
  await native.setProperty('sub-auto', 'no');
  await native.setProperty('audio-file-auto', 'no');
  await native.setProperty('access-references', 'no');
  await native.setProperty('ordered-chapters', 'no');
  await native.setProperty('cache-on-disk', 'no');
  // The Store DLL has no Lua scripting or ytdl option.
  if (!Platform.isWindows) await native.setProperty('ytdl', 'no');
}

class LocalPlayer extends StatefulWidget {
  const LocalPlayer({super.key, required this.library, this.item, this.file})
    : assert((item == null) == (file == null));

  final StoreLibrary library;
  final LibraryVideo? item;
  final File? file;

  @override
  State<LocalPlayer> createState() => _LocalPlayerState();
}

class _LocalPlayerState extends State<LocalPlayer> {
  Player? _player;
  VideoController? _video;
  StreamSubscription<String>? _errors;
  StreamSubscription<bool>? _playing;
  Timer? _timer;
  PlaybackShutdownRegistration? _registration;
  late final Future<void> _opening;
  final _interrupted = Completer<void>();
  bool _failed = false, _closing = false, _ready = false, _saveFailed = false;

  @override
  void initState() {
    super.initState();
    if (PlaybackShutdown.shared.isShuttingDown) {
      _failed = true;
      return;
    }
    _registration = PlaybackShutdown.shared.register(
      name: 'Local video',
      close: _close,
    );
    _opening = _start();
  }

  Future<void> _start() async {
    try {
      final player = _player = Player(configuration: localConfiguration);
      _errors = player.stream.error.listen((message) {
        if (_closing || !localFileFailure(message)) return;
        if (!_interrupted.isCompleted) _interrupted.complete();
        if (mounted) setState(() => _failed = true);
      });
      final render = await storeRenderConfiguration(
        isWindows: Platform.isWindows,
        isLinux: Platform.isLinux,
      );
      if (_closing || _failed) return;
      final video = _video = VideoController(
        player,
        configuration: VideoControllerConfiguration(
          // Prefer Direct3D 11 on Windows. The plugin has a software fallback.
          enableHardwareAcceleration: render.hardware,
          hwdec: render.hwdec,
        ),
      );
      await configureLocalPlayer(player);
      if (_closing) return;
      await player
          .open(
            Media(widget.file?.uri.toString() ?? 'asset:///assets/sample.mp4'),
            play: false,
          )
          .timeout(const Duration(seconds: 20));
      if (_closing || _failed) return;
      final previous = widget.item?.progress;
      if (previous != null && !previous.completed && previous.position > 0) {
        var duration = player.state.duration;
        if (duration == Duration.zero) {
          duration = await player.stream.duration
              .firstWhere((d) => d > Duration.zero)
              .timeout(
                const Duration(seconds: 3),
                onTimeout: () => Duration.zero,
              );
        }
        if (_closing) return;
        if ((duration.inSeconds - previous.duration).abs() <= 2 &&
            previous.position < duration.inSeconds - 1) {
          await player.seek(Duration(seconds: previous.position));
        }
      }
      if (_closing) return;
      await player.play();
      final rendered = await Future.any([
        video.waitUntilFirstFrameRendered.then((_) => true),
        _interrupted.future.then((_) => false),
      ]).timeout(const Duration(seconds: 12), onTimeout: () => false);
      if (_closing || !mounted) return;
      if (!rendered || _failed) {
        setState(() => _failed = true);
        await player.pause();
        return;
      }
      setState(() => _ready = true);
      if (widget.item != null) {
        _playing = player.stream.playing.listen((playing) {
          if (!playing && !_closing) unawaited(_save());
        });
        _timer = Timer.periodic(const Duration(seconds: 10), (_) {
          if (!_closing && player.state.playing) unawaited(_save());
        });
      }
    } catch (_) {
      if (mounted && !_closing) setState(() => _failed = true);
    }
  }

  Future<void> _save() async {
    final item = widget.item;
    final state = _player?.state;
    if (!_ready ||
        _failed ||
        item == null ||
        state == null ||
        state.duration.inSeconds <= 0) {
      return;
    }
    final duration = state.duration.inSeconds;
    final position = state.position.inSeconds.clamp(0, duration);
    try {
      await widget.library.setProgress(
        item.id,
        EpisodeProgress(
          position,
          duration,
          completed:
              state.completed || (duration > 2 && position >= duration - 1),
          savedAt: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      if (_saveFailed && mounted && !_closing) {
        setState(() => _saveFailed = false);
      }
    } catch (_) {
      if (mounted && !_closing) setState(() => _saveFailed = true);
    }
  }

  Future<void> _close() async {
    _closing = true;
    if (!_interrupted.isCompleted) _interrupted.complete();
    _timer?.cancel();
    await _opening;
    try {
      await _playing?.cancel();
      await _errors?.cancel();
      await _save();
    } finally {
      await _player?.dispose();
    }
  }

  @override
  void dispose() {
    // The shared closer retains cleanup errors until desktop shutdown.
    unawaited(_registration?.close().catchError((Object _) {}));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final film = widget.item?.film;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: Text(
          widget.item?.title ??
              context.words(
                'Atardecer · Muestra de vídeo',
                'Atardecer · Video sample',
              ),
        ),
        actions: [
          if (_saveFailed)
            Tooltip(
              message: context.words(
                'No se guardó el progreso',
                'Progress was not saved',
              ),
              child: const Icon(Icons.warning_amber_rounded),
            ),
          if (film != null)
            IconButton(
              tooltip: context.words(
                'Créditos y licencia',
                'Credits and license',
              ),
              icon: const Icon(Icons.info_outline),
              onPressed: () => showDialog<void>(
                context: context,
                builder: (context) => AlertDialog(
                  scrollable: true,
                  content: FilmCredit(film),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(context.words('Cerrar', 'Close')),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
      body: _failed
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  context.words(
                    'No se pudo reproducir este vídeo. Prueba con otro archivo.',
                    'Could not play this video. Try a different file.',
                  ),
                ),
              ),
            )
          : !_ready
          ? const Center(child: CircularProgressIndicator())
          : Video(controller: _video!),
    );
  }
}
