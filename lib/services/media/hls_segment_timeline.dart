import 'dart:typed_data';

import 'package:jiruhub/data/services/hls_source_manifest.dart';

/// Only complete, unencrypted MPEG-TS VOD playlists with one object per
/// segment. Unknown directives must stay with the native HLS demuxer.
class HlsSegmentTimeline {
  HlsSegmentTimeline._(this.urls, this.starts, this.sequence, this.target);
  final List<Uri> urls;
  // Start times in microseconds, plus the end of the final segment.
  final List<int> starts;
  final int sequence, target;

  static HlsSegmentTimeline? parse(Uri base, String text) {
    final lines = text.trim().split('\n').map((line) => line.trim());
    if (lines.first != '#EXTM3U') return null;
    final urls = <Uri>[];
    final starts = [0];
    int? sequence, target, duration;
    var ended = false;
    for (final line in lines.skip(1)) {
      if (line.isEmpty) continue;
      if (ended) return null;
      if (line == '#EXT-X-ENDLIST') {
        ended = true;
      } else if (line.startsWith('#EXTINF:')) {
        if (duration != null) return null;
        final value = double.tryParse(line.substring(8).split(',').first);
        if (value == null || !value.isFinite || value < .1 || value > 12) return null;
        duration = (value * 1000000).round();
      } else if (line.startsWith('#EXT-X-MEDIA-SEQUENCE:')) {
        if (sequence != null || urls.isNotEmpty) return null;
        sequence = int.tryParse(line.split(':').last);
        if (sequence == null || sequence < 0) return null;
      } else if (line.startsWith('#EXT-X-TARGETDURATION:')) {
        if (target != null) return null;
        target = int.tryParse(line.split(':').last);
        if (target == null || target < 1 || target > 12) return null;
      } else if (line.startsWith('#')) {
        if (line.startsWith('#EXT') &&
            line != '#EXT-X-INDEPENDENT-SEGMENTS' &&
            line != '#EXT-X-PLAYLIST-TYPE:VOD' &&
            !RegExp(r'^#EXT-X-VERSION:\d+$').hasMatch(line)) {
          return null;
        }
      } else {
        if (duration == null ||
            urls.length >= 4096 ||
            line.length > 8192 ||
            line.contains(r'{$') ||
            line.contains(r'\')) {
          return null;
        }
        final relative = Uri.tryParse(line);
        if (relative == null) return null;
        final url = base.resolveUri(relative);
        if (!HlsSourceManifest.httpUri(url) ||
            !HlsSourceManifest.sameOrigin(base, url) ||
            url.hasFragment ||
            !url.path.toLowerCase().endsWith('.ts')) {
          return null;
        }
        urls.add(url);
        starts.add(starts.last + duration);
        duration = null;
      }
    }
    if (!ended || duration != null || target == null || urls.length < 2) return null;
    return HlsSegmentTimeline._(urls, starts, sequence ?? 0, target);
  }

  bool alignedWith(HlsSegmentTimeline other) {
    if (sequence != other.sequence ||
        target != other.target ||
        starts.length != other.starts.length) {
      return false;
    }
    for (var i = 0; i < starts.length; i++) {
      if ((starts[i] - other.starts[i]).abs() > 20000) return false;
    }
    return true;
  }

  // Never copy provider directives or remote URLs into the local playlist.
  String playlist() {
    final out = StringBuffer(
      '#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-PLAYLIST-TYPE:VOD\n'
      '#EXT-X-TARGETDURATION:$target\n#EXT-X-MEDIA-SEQUENCE:$sequence\n',
    );
    for (var i = 0; i < urls.length; i++) {
      final length = (starts[i + 1] - starts[i]) / 1000000;
      out.writeln('#EXTINF:${length.toStringAsFixed(6)},\n$i.ts');
    }
    return (out..writeln('#EXT-X-ENDLIST')).toString();
  }
}

/// Verify the switch point before committing bytes to mpv. The segment must
/// start a self-contained AVC picture, with the same PID layout, ADTS audio
/// configuration and presentation clock as the currently playing stream.
class HlsTsBoundary {
  HlsTsBoundary._(this.video, this.audio, this.config, this.origin, this.audioOffset);
  final int video, audio, config, origin, audioOffset;

  bool matches(HlsTsBoundary other) =>
      video == other.video &&
      audio == other.audio &&
      config == other.config &&
      (origin - other.origin).abs() <= 4500 && // 50 ms at 90 kHz
      (audioOffset - other.audioOffset).abs() <= 9000; // Allow AAC frame rounding.

  static int? _pts(Uint8List bytes, int p, int data) {
    if (bytes[p + 7] & 0x80 == 0 ||
        data < p + 14 ||
        bytes[p + 9] & bytes[p + 11] & bytes[p + 13] & 1 == 0) {
      return null;
    }
    return (bytes[p + 9] & 14) << 29 |
        bytes[p + 10] << 22 |
        (bytes[p + 11] & 254) << 14 |
        bytes[p + 12] << 7 |
        bytes[p + 13] >> 1;
  }

  static HlsTsBoundary? read(Uint8List bytes, int startUs) {
    if (bytes.length % 188 != 0) return null;
    int? video, audio, pts, audioPts, config;
    var sps = false, pps = false, idr = false, zeros = 0;
    // Only inspect the first PES headers and the first slice, never decode
    // frames or scan an unbounded video body on the UI isolate.
    for (var i = 0; i + 188 <= bytes.length && i < 512 * 1024; i += 188) {
      if (bytes[i] != 0x47 || bytes[i + 1] & 0x80 != 0 || bytes[i + 3] & 0xc0 != 0) return null;
      final pid = (bytes[i + 1] & 31) << 8 | bytes[i + 2];
      if (bytes[i + 3] & 0x10 == 0) continue;
      final end = i + 188;
      var p = i + 4;
      if (bytes[i + 3] & 0x20 != 0) p += 1 + bytes[p];
      if (p >= end) return null;
      if (bytes[i + 1] & 0x40 != 0) {
        if (p + 14 > end || bytes[p] != 0 || bytes[p + 1] != 0 || bytes[p + 2] != 1) continue;
        final stream = bytes[p + 3];
        final data = p + 9 + bytes[p + 8];
        if (stream & 0xf0 == 0xe0 && video == null) {
          if (data >= end || (pts = _pts(bytes, p, data)) == null) return null;
          video = pid;
          p = data;
        } else if (stream & 0xe0 == 0xc0 && audio == null) {
          if (data + 4 > end || bytes[data] != 255 || bytes[data + 1] & 0xf6 != 0xf0) return null;
          audioPts = _pts(bytes, p, data);
          if (audioPts == null) return null;
          audio = pid;
          config = bytes[data + 2] << 2 | bytes[data + 3] >> 6;
        } else if (video == pid && !idr) {
          return null;
        }
      }
      if (pid == video && !idr) {
        for (; p < end; p++) {
          if (zeros >= 2 && bytes[p] == 1 && p + 1 < end) {
            final nal = bytes[p + 1] & 31;
            if (nal == 7) sps = true;
            if (nal == 8) pps = true;
            if (nal == 1) return null;
            if (nal == 5) {
              idr = sps && pps;
              break;
            }
          }
          zeros = bytes[p] == 0 ? zeros + 1 : 0;
        }
      }
      if (idr &&
          video != null &&
          audio != null &&
          config != null &&
          pts != null &&
          audioPts != null) {
        if (audio == video) return null;
        return HlsTsBoundary._(video, audio, config, pts - (startUs * 9 ~/ 100), audioPts - pts);
      }
    }
    return null;
  }
}
