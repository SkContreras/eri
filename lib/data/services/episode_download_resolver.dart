import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'episode_download_manager.dart';
import 'episode_download_transport.dart';

const episodeDownloadFolderKey = 'episode_download_folder_v1';

final episodeDownloads = EpisodeDownloadManager(
  directory: () {
    final saved = JiruHubStorage.settings.get(episodeDownloadFolderKey);
    return Directory(saved is String && p.isAbsolute(saved) ? saved :
      p.join(JiruHubDirectory.getDirectory, 'episode-downloads'));
  },
  resolver: resolveEpisodeDownloads,
);

/// One resolver for all extensions. Only explicit download-capability results
/// are eligible. Playback-only alternatives, embeds and torrents are not
/// silently converted into downloadable streams.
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
    final cancellation = DiscoverCancellation(isCurrent: allowed);
    final detach = token.onCancel(cancellation.cancel);
    try {
      final value = await DiscoverRequestScheduler.shared.schedule(runtime, cancellation,
        () => runtime.watchForDownload(candidate.episodeUrl), background: true);
      token.check();
      if (!allowed() || value is! ExtensionBangumiWatch) continue;
      for (final watch in [value, ...value.downloadAlternatives]) {
        if (!watch.downloadAllowed ||
            (watch.type != ExtensionWatchBangumiType.mp4 &&
             watch.type != ExtensionWatchBangumiType.hls)) continue;
        final uri = Uri.tryParse(watch.url);
        if (uri == null || !EpisodeDownloadTransport.validUri(uri)) continue;
        // An explicit audio choice must not change when switching servers.
        if (watch != value && watch.audioTrack != value.audioTrack) continue;
        final key = candidate.package + '\n' + watch.type.name + '\n' + uri.toString();
        if (!seen.add(key)) continue;
        final audio = watch.audioTrack == null ? null : Uri.tryParse(watch.audioTrack!);
        if (watch.audioTrack != null && (audio == null || !EpisodeDownloadTransport.validUri(audio))) {
          resolutionFailed = true; continue;
        }
        final subtitles = <DownloadSubtitle>[];
        var valid = true;
        for (final sub in watch.subtitles ?? const <ExtensionBangumiWatchSubtitle>[]) {
          final parsed = Uri.tryParse(sub.url);
          if (parsed == null || !EpisodeDownloadTransport.validUri(parsed)) {
            valid = false; break;
          }
          subtitles.add(DownloadSubtitle(parsed, sub.title));
        }
        if (!valid) continue;
        yielded = true;
        yield DownloadMedia(uri, hls: watch.type == ExtensionWatchBangumiType.hls,
          audio: audio,
          headers: Map.unmodifiable(watch.headers ?? const <String,String>{}),
          subtitles: subtitles, lowData: request.lowData, allowed: allowed);
      }
    } catch (_) {
      token.check();
      resolutionFailed = true;
      // Try the next verified, compatible source without exposing credentials.
    } finally {
      detach();
      cancellation.cancel();
    }
  }
  if (!yielded && resolutionFailed) throw const DownloadFailure('resolutionError');
}
