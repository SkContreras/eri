import 'package:jiruhub/data/services/source_quality.dart';
import 'package:media_kit/media_kit.dart';

/// A local snapshot of the active decoder. Never populated from playlist
/// labels, other variants, URLs or the provider's playback history.
class EpisodeMediaInfo {
  const EpisodeMediaInfo._({
    required this.resolution,
    this.videoCodec,
    this.fps,
    this.transfer,
    this.videoBitrate,
    this.audioCodec,
    this.audioLanguage,
    this.sampleRate,
    this.channels,
    this.audioBitrate,
    this.decoder, this.decoderDrops, this.outputDrops, this.bufferSeconds, this.startupMs,
  });

  final String resolution;
  final String? videoCodec, transfer, audioCodec, audioLanguage;
  final double? fps;
  final String? decoder;
  final int? decoderDrops, outputDrops, startupMs;
  final double? bufferSeconds;
  final int? videoBitrate, sampleRate, channels, audioBitrate;

  /// dw/dh and PlayerState.width/height include display aspect and rotation.
  static ({int width, int height})? frame(VideoParams params) {
    final w = params.w, h = params.h;
    if (w == null || h == null || w <= 0 || h <= 0) return null;
    return (width: w, height: h);
  }

  static String resolutionOf(VideoParams params) {
    final size = frame(params);
    return size == null ? '' : '${size.width}×${size.height}';
  }

  // Read on demand, while the details panel is visible. Packet rates are
  // estimates for the current tracks and may be unavailable at startup.
  static Future<EpisodeMediaInfo?> read(Player player, {int? startupMs}) async {
    final native = player.platform;
    final state = player.state;
    if (frame(state.videoParams) == null) return null;
    final props = <String, String>{};
    if (native is NativePlayer) {
      for (final key in const [
        'hwdec-current', 'decoder-frame-drop-count', 'frame-drop-count', 'demuxer-cache-duration',
        'vid', 'aid', 'current-tracks/video/codec', 'current-tracks/audio/codec',
        'current-tracks/audio/lang', 'container-fps', 'video-bitrate', 'audio-bitrate',
      ]) {
        try {
          final value = await native.getProperty(key, waitForInitialization: false);
          if (value.isNotEmpty) props[key] = value;
        } catch (_) {
          // Older mpv versions can omit individual track properties.
        }
      }
    }
    if (startupMs != null) props['startup-ms'] = '$startupMs';
    return fromState(state, props);
  }

  static EpisodeMediaInfo? fromState(PlayerState state, [Map<String, String> props = const {}]) {
    final resolution = resolutionOf(state.videoParams);
    final vid = props['vid'] ?? state.track.video.id;
    final aid = props['aid'] ?? state.track.audio.id;
    if (resolution.isEmpty || vid == 'no') return null;

    bool matches(String selection, String id) =>
        id != 'auto' && id != 'no' && (selection == 'auto' || id == selection);
    final video = state.tracks.video.where((t) =>
        matches(vid, t.id) && t.albumart != true && t.image != true).singleOrNull;
    final audio = state.tracks.audio.where((t) => matches(aid, t.id)).singleOrNull;
    String? token(String? value) => value != null &&
        RegExp(r'^[a-zA-Z0-9_.-]{1,32}$').hasMatch(value) ? value : null;
    int? rate(String key) {
      final bits = double.tryParse(props[key] ?? '');
      if (bits == null || !bits.isFinite || bits < 1 || bits > 10000000000) return null;
      return bits.round();
    }

    int? counter(String key) {
      final value = int.tryParse(props[key] ?? '');
      return value != null && value >= 0 ? value : null;
    }

    final hwdec = token(props['hwdec-current']);
    final seconds = double.tryParse(props['demuxer-cache-duration'] ?? '');
    final codec = token(props['current-tracks/video/codec']) ?? token(video?.codec);
    final language = token(props['current-tracks/audio/lang']) ?? token(audio?.language);
    final audioCodec = token(props['current-tracks/audio/codec']) ?? token(audio?.codec);
    final params = state.audioParams;
    return EpisodeMediaInfo._(
      resolution: resolution,
      decoder: hwdec == 'no' ? 'CPU' : hwdec,
      decoderDrops: counter('decoder-frame-drop-count'),
      outputDrops: counter('frame-drop-count'),
      startupMs: counter('startup-ms'),
      bufferSeconds: seconds != null && seconds.isFinite && seconds >= 0 ? seconds : null,
      videoCodec: StreamQuality.codecFamily(codec) ?? codec?.toUpperCase(),
      fps: StreamQuality.boundedDouble(double.tryParse(props['container-fps'] ?? ''), 240)
          ?? StreamQuality.boundedDouble(video?.fps, 240),
      transfer: switch (state.videoParams.gamma?.toLowerCase()) {
        'pq' || 'smpte2084' => 'PQ',
        'hlg' || 'arib-std-b67' => 'HLG',
        _ => null,
      },
      videoBitrate: rate('video-bitrate'),
      audioCodec: aid == 'no' ? null : audioCodec?.toUpperCase(),
      audioLanguage: aid == 'no' || language?.toLowerCase() == 'und' ? null : language,
      sampleRate: aid == 'no' ? null : StreamQuality.boundedInt(params.sampleRate, 768000)
          ?? StreamQuality.boundedInt(audio?.samplerate, 768000),
      channels: aid == 'no' ? null : StreamQuality.boundedInt(params.channelCount, 128)
          ?? StreamQuality.boundedInt(audio?.channelscount, 128),
      audioBitrate: aid == 'no' ? null : rate('audio-bitrate'),
    );
  }
}
