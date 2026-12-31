import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/services/episode_download_manager.dart';
import 'package:jiruhub/data/services/episode_download_resolver.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/pages/downloads_page.dart';

class _Settings extends Fake implements Box<dynamic> {
  _Settings(this.folder);
  final String folder;

  @override
  dynamic get(dynamic key, {dynamic defaultValue}) =>
      key == episodeDownloadFolderKey ? folder : defaultValue;
}

void main() {
  setUpAll(() async {
    final root = await Directory.systemTemp.createTemp('eri-download-page-');
    addTearDown(() => root.delete(recursive: true));
    JiruHubStorage.settings = _Settings(root.path);
    for (var i = 1; i <= 5; i++) {
      final entry =
          DownloadEntry(
              id: EpisodeDownloadRequest.hashIdentity(['example', i]),
              title: 'Example',
              seriesKey: EpisodeDownloadRequest.hashIdentity(['example']),
              group: 'S1',
              episode: '$i',
            )
            ..state = DownloadState.failed
            ..error = 'transferError';
      final data = entry.toJson();
      if (i == 1) {
        const candidate = DownloadCandidate(
          'fixture',
          '1',
          '/episode/1',
          stableLocator: true,
        );
        data['retry'] = [candidate.toRetryJson()];
      }
      final job = await Directory('${root.path}/${entry.id}').create();
      await File('${job.path}/record.json').writeAsString(jsonEncode(data));
    }
    await episodeDownloads.initialize();
    for (final entry in episodeDownloads.entries) {
      if (entry.episode == '1' || entry.episode == '2') continue;
      final active = entry.episode == '3';
      entry
        ..error = null
        ..state = active ? DownloadState.downloading : DownloadState.queued
        ..received = active ? 128 : 0
        ..total = active ? 512 : null;
    }
  });

  testWidgets(
    'only active transfers show progress and retry reflects available sources',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(const MaterialApp(home: DownloadsPage()));
      await tester.pump();
      expect(find.text('Queued'), findsNWidgets(2));
      expect(find.text('Downloading'), findsOneWidget);
      expect(find.text('25%'), findsOneWidget);
      final bars = tester.widgetList<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      expect(
        bars.where((bar) => bar.semanticsLabel == null).map((bar) => bar.value),
        [0.25],
      );
      expect(find.byTooltip('Resume / retry'), findsOneWidget);
      expect(find.textContaining('You can retry the download'), findsOneWidget);
      expect(find.textContaining('Reopen the episode'), findsOneWidget);
    },
  );
}
