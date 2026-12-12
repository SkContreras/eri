import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/source_quality.dart';
import 'package:jiruhub/services/media/episode_media_info.dart';
import 'package:jiruhub/views/pages/watch/video/episode_media_details.dart';
import 'package:media_kit/media_kit.dart';

const state = PlayerState(
  width: 1920, height: 1080,
  videoParams: VideoParams(w: 1440, h: 1080, dw: 1920, dh: 1080, gamma: 'pq'),
  tracks: Tracks(
    video: [
      VideoTrack('auto', null, null), VideoTrack('no', null, null),
      VideoTrack('2', null, null, codec: 'mjpeg', albumart: true),
      VideoTrack('1', null, null, codec: 'h264', fps: 23.976),
    ],
    audio: [
      AudioTrack('1', null, 'jpn', codec: 'aac', samplerate: 44100),
      AudioTrack('2', null, 'spa', codec: 'opus', samplerate: 48000, channelscount: 2),
    ],
  ),
);

void main() {
  test('uses decoder pixels even with constant height, aspect correction or rotation', () {
    expect(EpisodeMediaInfo.fromState(state)?.resolution, '1440×1080');
    final wide = state.copyWith(videoParams: const VideoParams(w: 1920, h: 1080, rotate: 90));
    expect(EpisodeMediaInfo.fromState(wide)?.resolution, '1920×1080');
    expect(EpisodeMediaInfo.fromState(state.copyWith(videoParams: const VideoParams(h: 1080))), isNull);
    expect(EpisodeMediaInfo.fromState(const PlayerState()), isNull);
  });

  test('active track and packet estimates never come from another audio or cover track', () {
    final info = EpisodeMediaInfo.fromState(state, const {
      'aid': '2', 'video-bitrate': '3100000.25', 'audio-bitrate': '95000',
    })!;
    expect(info.videoCodec, 'H.264');
    expect(info.transfer, 'PQ');
    expect(info.videoBitrate, 3100000);
    expect(info.fps, 23.976);
    expect(info.audioBitrate, 95000);
    expect(info.audioLanguage, 'spa');
    expect(info.audioCodec, 'OPUS');
    expect(info.sampleRate, 48000);
    expect(info.channels, 2);
    expect(EpisodeMediaInfo.fromState(state)?.audioCodec, isNull);
    expect(EpisodeMediaInfo.fromState(state)?.audioLanguage, isNull);
  });

  test('unavailable rates, disabled audio and malformed metadata stay unknown', () {
    final info = EpisodeMediaInfo.fromState(state, const {
      'vid': '3', 'aid': 'no', 'video-bitrate': 'NaN', 'container-fps': 'Infinity',
      'audio-bitrate': '95000', 'current-tracks/audio/codec': 'ac3',
      'current-tracks/video/codec': 'https://example.test/private',
    })!;
    expect(info.videoCodec, isNull);
    expect(info.videoBitrate, isNull);
    expect(info.fps, isNull);
    expect(info.audioBitrate, isNull);
    expect(info.audioCodec, isNull);
    expect(info.channels, isNull);
    expect(EpisodeMediaInfo.fromState(state, const {'vid': 'no'}), isNull);
    expect(StreamQuality.formatFps(24000 / 1001), '23.976 fps');
    expect(StreamQuality.formatFps(30), '30 fps');
    expect(StreamQuality.formatRate(64000), '64.0 kb/s');
  });

  test('reports real hwdec, cache and separate zero-valued drop counters', () {
    final info = EpisodeMediaInfo.fromState(state, const {
      'hwdec-current': 'vaapi-copy', 'decoder-frame-drop-count': '2',
      'frame-drop-count': '0', 'demuxer-cache-duration': '13.5',
      'startup-ms': '79',
    })!;
    expect(info.decoder, 'vaapi-copy');
    expect(info.decoderDrops, 2);
    expect(info.outputDrops, 0);
    expect(info.bufferSeconds, 13.5);
    expect(info.startupMs, 79);
    final broken = EpisodeMediaInfo.fromState(state, const {
      'hwdec-current': 'https://secret.test/', 'frame-drop-count': '-1',
      'demuxer-cache-duration': 'NaN',
    })!;
    expect(broken.decoder, isNull);
    expect(broken.outputDrops, isNull);
    expect(broken.bufferSeconds, isNull);
  });

  testWidgets('single-quality playback shows live details and stops polling on close', (tester) async {
    var reads = 0;
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: Center(child: SizedBox(width: 270, child: EpisodeMediaDetails(
        resolution: '1440×1080',
        hasVariants: false,
        read: () async => EpisodeMediaInfo.fromState(state, {
          'hwdec-current': 'no', 'startup-ms': '123', 'demuxer-cache-duration': '7.5',
          'aid': '2', 'video-bitrate': ++reads == 1 ? '2500000' : '3500000',
        }),
      ))),
    ));
    await tester.pump();
    expect(find.textContaining('1440×1080 · H.264 · 23.976 fps · PQ · ≈ 2.50 Mb/s'), findsOneWidget);
    expect(find.textContaining('CPU · video.startup 123 ms · video.buffered 7.5 s'), findsOneWidget);
    expect(find.textContaining('OPUS · SPA · 48000 Hz'), findsOneWidget);
    expect(find.text('video.hls-variants'), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(find.textContaining('≈ 3.50 Mb/s'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
    expect(reads, 2);
    expect(tester.takeException(), isNull);
  });
}
