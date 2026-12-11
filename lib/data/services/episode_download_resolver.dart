import 'dart:io';
import 'dart:async';
import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'package:jiruhub/data/services/public_video_resolver.dart';
import 'episode_download_manager.dart';
import 'episode_download_source.dart';
import 'episode_download_transport.dart';

const episodeDownloadFolderKey = 'episode_download_folder_v1';

final episodeDownloads = EpisodeDownloadManager(
  directory: () {
    final saved = JiruHubStorage.settings.get(episodeDownloadFolderKey);
    return Directory(saved is String && p.isAbsolute(saved) ? saved :
      p.join(JiruHubDirectory.getDirectory, 'episode-downloads'));
  },
  resolver: resolveEpisodeDownloads,
  spaceProbe: downloadFreeBytes,
);


/// Best-effort native volume query. No shell interpolation of the chosen
/// folder; unsupported environments retain the application quota.
Future<int?> downloadFreeBytes(Directory folder) async {
  Process? process;
  try {
    if (Platform.isLinux || Platform.isAndroid) {
      process = await Process.start(Platform.isAndroid ? '/system/bin/df' : 'df',
        ['-Pk',folder.path], runInShell:false);
    } else if (Platform.isWindows) {
      process = await Process.start('powershell.exe', [
        '-NoProfile','-NonInteractive','-Command',
        r'[System.IO.DriveInfo]::new([System.IO.Path]::GetPathRoot($env:ERI_DOWNLOAD_ROOT)).AvailableFreeSpace'
      ], environment:{'ERI_DOWNLOAD_ROOT':folder.path},runInShell:false);
    } else { return null; }
    final stdout = process.stdout.transform(utf8.decoder).join();
    final stderr = process.stderr.drain<void>();
    final code = await process.exitCode.timeout(const Duration(seconds:3));
    final value = await stdout;
    await stderr;
    if (code != 0) return null;
    if (Platform.isWindows) return int.tryParse(value.trim());
    final rows=value.trimRight().split('\n');
    final match=RegExp(r'\s+\d+\s+\d+\s+(\d+)\s+\d+%\s+').firstMatch(rows.last);
    final available=int.tryParse(match?.group(1)??'');
    return available==null ? null : available*1024;
  } catch (_) {
    process?.kill();
    return null;
  }
}

/// Resolve the selected source first, then compatible episode destinations.
/// Each source can supply direct media, advertised servers or a player page
/// with public media links, without constructing a playback controller.
Stream<DownloadMedia> resolveEpisodeDownloads(EpisodeDownloadRequest request,
    DownloadToken token) async* {
  final seen = <String>{};
  bool resolutionFailed = false, yielded = false;
  for (final candidate in request.candidates.take(12)) {
    token.check();
    final runtime = ExtensionUtils.runtimes[candidate.package];
    if (runtime == null) continue;
    bool allowed() => !token.cancelled &&
      identical(ExtensionUtils.runtimes[candidate.package], runtime) &&
      runtime.isAvailable && runtime.extension.version == candidate.version &&
      runtime.extension.type == ExtensionType.bangumi &&
      SearchSourceAccess.canOpen(candidate.package);
    if (!allowed()) continue;
    Future<Object?> resolve(String episodeUrl) async {
      token.check();
      if (!allowed()) throw const DownloadFailure('sourceUnavailable');
      final cancellation = DiscoverCancellation(isCurrent: allowed);
      final detach = token.onCancel(cancellation.cancel);
      try {
        // The scheduler bounds queue wait and execution separately. Starting
        // another timer here would expire a download before its source runs.
        final result = await DiscoverRequestScheduler.shared.schedule(runtime,
          cancellation, () => runtime.watchForDownload(episodeUrl), background: true);
        token.check();
        if (!allowed()) throw const DownloadFailure('sourceUnavailable');
        return result;
      } finally {
        detach();
        cancellation.cancel();
      }
    }
    try {
      final value = await resolve(candidate.episodeUrl);
      token.check();
      if (!allowed() || value is! ExtensionBangumiWatch) continue;
      await for (final source in episodeDownloadSources(value,
          resolveEpisode: resolve,
          resolvePublic: (address) => PublicVideoResolver.resolve(address,
            isActive: allowed), token: token, allowed: allowed)) {
        for (final media in episodeDownloadMedia(source,
            lowData: request.lowData, allowed: allowed)) {
          final headers = media.headers.entries.toList()..sort((a,b)=>a.key.compareTo(b.key));
          final key = jsonEncode([candidate.package,media.hls,media.uri.toString(),
            media.audio?.toString(),for(final h in headers)[h.key,h.value],
            for(final sub in media.subtitles)[sub.uri.toString(),sub.title]]);
          if (!seen.add(key)) continue;
          yielded = true;
          yield media;
        }
      }
    } catch (_) {
      token.check();
      resolutionFailed = true;
      // Try the next verified, compatible source without exposing credentials.
    }
  }
  if (!yielded && resolutionFailed) throw const DownloadFailure('resolutionError');
}


/// Pure provider contract, shared by resolution and offline regression tests.
/// A missing capability flag preserves compatibility with existing extensions.
/// Only direct media and declared download alternatives are considered here.
Iterable<DownloadMedia> episodeDownloadMedia(ExtensionBangumiWatch value,
    {bool lowData=false, bool Function()? allowed}) sync* {
  for (final watch in [value,...value.downloadAlternatives]) {
    if (watch.downloadAllowed == false ||
        (watch.type!=ExtensionWatchBangumiType.mp4 && watch.type!=ExtensionWatchBangumiType.hls)) continue;
    if (watch!=value && watch.audioTrack!=value.audioTrack) continue;
    final uri=Uri.tryParse(watch.url);
    if (uri==null || !EpisodeDownloadTransport.validUri(uri)) continue;
    final audio=watch.audioTrack==null?null:Uri.tryParse(watch.audioTrack!);
    if (watch.audioTrack!=null && (audio==null || !EpisodeDownloadTransport.validUri(audio))) continue;
    final subtitles=<DownloadSubtitle>[];
    var valid=true;
    for (final sub in watch.subtitles??const <ExtensionBangumiWatchSubtitle>[]) {
      final parsed=Uri.tryParse(sub.url);
      if (parsed==null || !EpisodeDownloadTransport.validUri(parsed)) {
        valid=false; break;
      }
      subtitles.add(DownloadSubtitle(parsed,sub.title));
    }
    if (!valid) continue;
    yield DownloadMedia(uri,hls:watch.type==ExtensionWatchBangumiType.hls,
      audio:audio,headers:Map.unmodifiable(watch.headers??const <String,String>{}),
      subtitles:subtitles,lowData:lowData,allowed:allowed);
  }
}
