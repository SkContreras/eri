import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/controllers/tracking_page_controller.dart';
import 'package:jiruhub/data/providers/anilist_provider.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/widgets/button.dart';
import 'package:jiruhub/views/widgets/progress.dart';

/// Keep one request per mounted view. A normal edit can reuse the current
/// view, but FutureBuilder must never retain a previous account's snapshot.
mixin AniListSession<T extends StatefulWidget> on State<T> {
  final tracking = Get.isRegistered<TrackingPageController>()
      ? Get.find<TrackingPageController>()
      : Get.put(TrackingPageController());
  late Future<Map<String, dynamic>> _data;
  CancelToken? _request;
  late final Worker _loginWorker;
  late final StreamSubscription<BoxEvent> _tokenChanges;
  (bool, String)? _session;
  int _generation = 0;

  @protected
  Future<Map<String, dynamic>> loadAniList(CancelToken cancellation);

  @override
  void initState() {
    super.initState();
    _load();
    _loginWorker = ever(tracking.anilistIsLogin, (_) => _authChanged());
    _tokenChanges = JiruHubStorage.settings
        .watch(key: SettingKey.aniListToken)
        .listen((_) => _authChanged());
    AniListProvider.collectionChanges.addListener(_refresh);
  }

  (bool, String) get _current =>
      (tracking.anilistIsLogin.value, AniListProvider.anilistToken);

  void _authChanged() {
    if (mounted && _session != _current) _refresh();
  }

  void _refresh() {
    if (mounted) setState(_load);
  }

  void _load() {
    _request?.cancel('AniList data changed');
    final session = _current;
    if (_session != session) _generation++;
    _session = session;
    if (!session.$1 || session.$2.isEmpty) {
      _request = null;
      _data = Future.value(<String, dynamic>{});
      return;
    }
    final request = _request = CancelToken();
    _data = loadAniList(request);
  }

  @protected
  void changeCollection() {
    _generation++;
    _load();
  }

  @protected
  Widget aniListContent(Widget Function(Map<String, dynamic>) content) =>
      FutureBuilder<Map<String, dynamic>>(
        // The key deliberately contains no credentials.
        key: ValueKey(_generation),
        future: _data,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(snapshot.error.toString()),
                PlatformButton(
                  onPressed: _refresh,
                  child: Text('common.retry'.i18n),
                ),
              ],
            );
          }
          final data = snapshot.data;
          return data == null
              ? const Center(child: ProgressRing())
              : content(data);
        },
      );

  @override
  void dispose() {
    _loginWorker.dispose();
    unawaited(_tokenChanges.cancel());
    AniListProvider.collectionChanges.removeListener(_refresh);
    _request?.cancel('AniList page closed');
    super.dispose();
  }
}
