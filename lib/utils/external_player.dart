import 'package:jiruhub/edition.dart';
import 'dart:io';

import 'package:android_intent_plus/android_intent.dart';
import 'package:jiruhub/data/services/episode_playback_options.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/utils/request.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher_string.dart';

Future<void> launchMobileExternalPlayer(String playUrl, String player) async {
  if (isTvEdition) return;
  switch (player) {
    case "vlc":
      await _launchExternalPlayer("vlc://$playUrl");
      break;
    case "other":
      await AndroidIntent(
        action: 'action_view',
        data: playUrl,
        type: 'video/*',
      ).launch();
      break;
  }
}

// Options after the URL apply only to that item, even when VLC is open.
// Never pass extension control fields, cookies or arbitrary VLC flags.
List<String> vlcArguments(String url, Map<String, String> headers) {
  if (!EpisodePlaybackOptions.web(url)) {
    throw const FormatException('Unsupported video URL');
  }
  final args = [url];
  for (final entry in headers.entries) {
    final value = entry.value.trim();
    if (value.isEmpty ||
        value.length > 4096 ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(value)) {
      continue;
    }
    switch (entry.key.toLowerCase()) {
      case 'referer':
        if (EpisodePlaybackOptions.web(value)) {
          args.add(':http-referrer=$value');
        }
      case 'user-agent':
        args.add(':http-user-agent=$value');
    }
  }
  return args;
}

Future<void> launchDesktopExternalPlayer(
  String playUrl,
  String player,
  Map<String, String> headers,
  List<ExtensionBangumiWatchSubtitle> subs, {
  required String? executable,
}) async {
  if ((Platform.isWindows || Platform.isLinux) &&
      (executable == null || !path.isAbsolute(executable))) {
    throw StateError('Player unavailable');
  }
  switch (player) {
    case "vlc":
      await Process.start(
        executable ?? 'vlc',
        vlcArguments(playUrl, headers),
        mode: ProcessStartMode.detached,
      );
    case "mpv":
      await _launchMpv(executable ?? 'mpv', playUrl, headers, subs);
    case "potplayer"
        when Platform.isWindows && EpisodePlaybackOptions.web(playUrl):
      await Process.start(executable!, [
        playUrl,
      ], mode: ProcessStartMode.detached);
    default:
      throw UnsupportedError('Unsupported external player');
  }
}

Future<void> _launchMpv(
  String executable,
  String url,
  Map<String, String> headers,
  List<ExtensionBangumiWatchSubtitle> subtitles,
) async {
  final arguments = [
    for (final header in headers.entries.where(
      (h) => !EpisodePlaybackOptions.internalHeader(h.key),
    ))
      if (header.key.toLowerCase() == 'user-agent')
        '--user-agent=${header.value}'
      else
        '--http-header-fields-append=${header.key}: ${header.value}',
  ];
  final subtitleDirectory = subtitles.isEmpty
      ? null
      : await (await getTemporaryDirectory()).createTemp('sameeri-mpv-');
  try {
    for (final (index, subtitle) in subtitles.indexed) {
      final suffix = path.url.extension(Uri.parse(subtitle.url).path);
      final extension = RegExp(r'^\.[a-zA-Z0-9]{1,8}$').hasMatch(suffix)
          ? suffix
          : '';
      final file = path.join(
        subtitleDirectory!.path,
        'subtitle-$index$extension',
      );
      await dio.download(subtitle.url, file);
      arguments.add('--sub-file=$file');
    }
    await Process.run(executable, [...arguments, '--', url]);
  } finally {
    await subtitleDirectory?.delete(recursive: true);
  }
}

Future<void> _launchExternalPlayer(String url) async {
  if (!await launchUrlString(url, mode: LaunchMode.externalApplication)) {
    throw Exception("Failed to launch $url");
  }
}
