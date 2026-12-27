import 'dart:io';
import 'package:jiruhub/utils/volume_space.dart';
import 'dart:async';
import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/log.dart';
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
  spaceProbe: volumeFreeBytes,
);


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
    Future<Object?> initialSource() async {
      try {
        return await resolve(candidate.episodeUrl);
      } catch (error) {
        // Only repeat a transient lookup when there is no compatible fallback.
        // Refusals, HTTP errors and malformed responses are never retried here.
        if (request.candidates.length != 1 || !allowed() ||
            (error is! TimeoutException && error is! SocketException)) {
          rethrow;
        }
        logger.info('[EpisodeDownload] transient lookup failure, retrying once');
        await Future<void>.delayed(const Duration(milliseconds: 500));
        return resolve(candidate.episodeUrl);
      }
    }
    try {
      final value = await initialSource();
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
    } catch (error) {
      token.check();
      logger.warning('[EpisodeDownload] lookup failed type=${error.runtimeType}');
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
