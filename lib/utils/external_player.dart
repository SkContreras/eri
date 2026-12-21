import 'package:jiruhub/edition.dart';
import 'dart:io';

import 'package:android_intent_plus/android_intent.dart';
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

// desktop
Future<void> launchDesktopExternalPlayer(
    String playUrl,
    String player,
    Map<String, String> headers,
    List<ExtensionBangumiWatchSubtitle> subs) async {
  //windows
  if (Platform.isWindows) {
    switch (player) {
      case "vlc":
        for (final root in {
          Platform.environment['ProgramW6432'],
          Platform.environment['ProgramFiles'],
          Platform.environment['ProgramFiles(x86)'],
        }.whereType<String>()) {
          final vlc = '$root\\VideoLAN\\VLC\\vlc.exe';
          if (await File(vlc).exists()) {
            await Process.start(vlc, [playUrl], mode: ProcessStartMode.detached);
            return;
          }
        }
        await Process.start('vlc.exe', [playUrl], mode: ProcessStartMode.detached);
        return;
      case "potplayer":
        await _launchExternalPlayer("potplayer://$playUrl");
        return;
    }
  }
  // Shared desktop players.
  switch (player) {
    case "vlc":
      await Process.run("vlc", [playUrl]);
      break;
    case "mpv":
      await _launchMpv(playUrl, headers, subs);
      break;
  }
}

Future<void> _launchMpv(String url, Map<String, String> headers,
    List<ExtensionBangumiWatchSubtitle> subtitles) async {
  final arguments = [
    for (final header in headers.entries)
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
      final file =
          path.join(subtitleDirectory!.path, 'subtitle-$index$extension');
      await dio.download(subtitle.url, file);
      arguments.add('--sub-file=$file');
    }
    await Process.run(
      Platform.isWindows ? 'mpv.exe' : 'mpv',
      [...arguments, '--', url],
    );
  } finally {
    await subtitleDirectory?.delete(recursive: true);
  }
}

Future<void> _launchExternalPlayer(String url) async {
  if (!await launchUrlString(url, mode: LaunchMode.externalApplication)) {
    throw Exception("Failed to launch $url");
  }
}
