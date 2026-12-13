import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:media_kit/media_kit.dart';

const episodeSubtitleExtensions = ['srt', 'vtt', 'ass', 'ssa'];

bool isEpisodeSubtitle(String file) =>
    episodeSubtitleExtensions.any((ext) => file.toLowerCase().endsWith('.$ext'));

/// Only transfer the URI and label back to Flutter. Reading the script header
/// off the UI isolate avoids decoding and re-encoding a whole file (including
/// embedded fonts) into a second temporary file before mpv can load it.
Future<SubtitleTrack> importEpisodeSubtitle(String path, String name) => Isolate.run(() {
  final file = File(path);
  final handle = file.openSync();
  try {
    final bytes = handle.readSync(16384);
    if (bytes.isEmpty) throw const FormatException('Empty subtitle file');
    String? title;
    if (_styledFile(name)) {
      final header = utf8.decode(bytes, allowMalformed: true);
      for (final line in const LineSplitter().convert(header)) {
        final text = line.trim();
        if (text.toLowerCase() == '[events]') break;
        if (text.toLowerCase().startsWith('title:')) {
          final value = text.substring(6).trim();
          if (value.isNotEmpty && value.length <= 120 && !value.contains('\uFFFD')) {
            title = value;
          }
          break;
        }
      }
    }
    return SubtitleTrack.uri(
      file.absolute.uri.toString(),
      title: title == null ? name : '$title · $name',
    );
  } finally {
    handle.closeSync();
  }
});

bool _styledFile(String? path) {
  final lower = path?.toLowerCase() ?? '';
  return lower.endsWith('.ass') || lower.endsWith('.ssa');
}

bool usesLibass(SubtitleTrack track, String? activeCodec) {
  if (track.id == 'no') return false;
  for (final codec in [activeCodec, track.codec]) {
    if (codec != null && codec.isNotEmpty) {
      return const {'ass', 'ssa'}.contains(codec.toLowerCase());
    }
  }
  return track.uri && _styledFile(Uri.tryParse(track.id)?.path) ||
      track.data && _styledFile(track.title);
}

SubtitleTrack? preferredEpisodeSubtitle(
  Iterable<SubtitleTrack> tracks, {
  required Object? title,
  required Object? language,
}) {
  SubtitleTrack? byLanguage;
  for (final track in tracks) {
    if (track.id == 'no' || track.id == 'auto') continue;
    if (title is String &&
        title.isNotEmpty &&
        title == track.title &&
        (language == null || language == track.language)) {
      return track;
    }
    if (language is String && language.isNotEmpty && language == track.language) {
      byLanguage ??= track;
    }
  }
  return byLanguage;
}

/// mpv owns the clock, font attachments and video surfaces. Its native libass
/// renderer handles positioned signs and karaoke without Flutter relayouts.
/// Plain subtitles retain Flutter's user-selected text style.
class EpisodeSubtitleRenderer {
  EpisodeSubtitleRenderer(this.native, this.onVisibility);
  final NativePlayer native;
  final void Function(bool visible) onVisibility;
  int _revision = 0;
  bool _nativeVisible = false;
  Future<void> _pending = Future.value();

  // Set up the decoder before opening the media. On mpv 0.37 changing
  // sub-ass invalidates preloaded ASS packets until playback advances.
  // Keep Flutter in charge of plain text by toggling only visibility.
  Future<void> prepare() {
    return _pending = _pending.then((_) async {
      try {
        await native.setProperty('sub-ass', 'yes');
      } catch (_) {
        // sync() checks availability before handing composition to mpv.
      }
    });
  }

  Future<void> sync(SubtitleTrack track) {
    final revision = ++_revision;
    return _pending = _pending.then((_) async {
      if (revision != _revision) return;
      String? codec;
      if (track.id != 'no' && track.id != 'auto') {
        try {
          codec = await native.getProperty(
            'current-tracks/sub/codec',
            waitForInitialization: false,
          );
        } catch (_) {
          // Older versions may only expose the track list.
        }
      }
      if (revision != _revision) return;
      final styled = track.id != 'auto' && usesLibass(track, codec);
      if (!styled && !_nativeVisible) {
        onVisibility(false);
        return;
      }
      var visible = false;
      try {
        if (styled) {
          final enabled = await native.getProperty('sub-ass', waitForInitialization: false);
          if (enabled == 'yes') {
            await native.setProperty('sub-visibility', 'yes', waitForInitialization: false);
            visible =
                await native.getProperty('sub-visibility', waitForInitialization: false) == 'yes';
          }
        }
      } catch (_) {
        // Restore Flutter text on players without native ASS support.
      }
      if (!visible) {
        try {
          await native.setProperty('sub-visibility', 'no', waitForInitialization: false);
        } catch (_) {}
      }
      _nativeVisible = visible;
      if (revision == _revision) onVisibility(visible);
    });
  }

  Future<void> close() {
    ++_revision;
    return _pending;
  }
}
