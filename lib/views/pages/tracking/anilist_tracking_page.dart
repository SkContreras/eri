import 'package:jiruhub/views/widgets/anilist_retry.dart';
import 'package:jiruhub/data/services/anilist_library_sync.dart';
import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_i18n/flutter_i18n.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/controllers/tracking_page_controller.dart';
import 'package:jiruhub/views/dialogs/anilist_login_dialog.dart';
import 'package:jiruhub/views/widgets/anilist_horizontal_list.dart';
import 'package:jiruhub/views/widgets/button.dart';
import 'package:jiruhub/views/widgets/card.dart';
import 'package:jiruhub/views/widgets/progress.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/data/providers/anilist_provider.dart';
import 'package:jiruhub/views/widgets/cache_network_image.dart';
import 'package:jiruhub/views/widgets/platform_widget.dart';
import 'package:fluent_ui/fluent_ui.dart' as fluent;

class AniListTrackingPage extends StatefulWidget {
  const AniListTrackingPage({super.key});

  @override
  State<AniListTrackingPage> createState() => _AniListTrackingPageState();
}

class _AniListTrackingPageState extends State<AniListTrackingPage> {
  final TrackingPageController c = Get.put(TrackingPageController());
  Future<Map<String, dynamic>>? _data;
  CancelToken? _loadCancellation;
  late final Worker _loginWorker;
  late final StreamSubscription<BoxEvent> _tokenChanges;
  (bool, String)? _loadedSession;

  @override
  void initState() {
    super.initState();
    _loadData();
    _loginWorker = ever(c.anilistIsLogin, (_) => _authChanged());
    _tokenChanges = JiruHubStorage.settings
        .watch(key: SettingKey.aniListToken)
        .listen((_) => _authChanged());
    AniListProvider.collectionChanges.addListener(_refreshData);
  }

  void _loadData() {
    _loadCancellation?.cancel('Tracking data is no longer current');
    _loadedSession = (c.anilistIsLogin.value, AniListProvider.anilistToken);
    if (c.anilistIsLogin.value) {
      _loadCancellation = CancelToken();
      _data = c.initAnilistData(cancelToken: _loadCancellation);
    } else {
      _loadCancellation = null;
      _data = null;
    }
  }

  void _refreshData() {
    if (mounted) setState(_loadData);
  }

  void _authChanged() {
    if (_loadedSession !=
        (c.anilistIsLogin.value, AniListProvider.anilistToken)) {
      _refreshData();
    }
  }

  Future<void> _login() => linkAniList(context,c);

  @override
  void dispose() {
    _loginWorker.dispose();
    _tokenChanges.cancel();
    AniListProvider.collectionChanges.removeListener(_refreshData);
    _loadCancellation?.cancel('Tracking page closed');
    super.dispose();
  }

  Widget _buildAndroid(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('anilist.title'.i18n),
        actions: [
          Obx(() {
            if (!c.anilistIsLogin.value) {
              return const SizedBox.shrink();
            }
            return PopupMenuButton<String>(
              itemBuilder: (context) {
                return [
                  PopupMenuItem<String>(
                    child: Text("common.logout".i18n),
                    onTap: () {
                      c.logoutAniList();
                    },
                  ),
                ];
              },
            );
          }),
        ],
      ),
      body: Obx(() {
        final isLogin = c.anilistIsLogin.value;
        if (isLogin) {
          return ListView(
            padding: const EdgeInsets.all(16),
            children: _buildContent(context),
          );
        }
        return Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: _buildContent(context),
          ),
        );
      }),
    );
  }

  Widget _buildDesktop(BuildContext context) {
    return Obx(() {
      final isLogin = c.anilistIsLogin.value;
      if (isLogin) {
        return ListView(
          padding: const EdgeInsets.symmetric(horizontal: 30, vertical: 20),
          children: _buildContent(context),
        );
      }
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: _buildContent(context),
        ),
      );
    });
  }

  List<Widget> _buildContent(BuildContext context) {
    if (!c.anilistIsLogin.value) {
      return [
        Container(
          width: 60,
          height: 60,
          decoration: BoxDecoration(
            image: const DecorationImage(
              image: AssetImage('assets/icon/anilist.jpg'),
            ),
            borderRadius: BorderRadius.circular(4),
          ),
        ),
        const SizedBox(height: 20),
        Text("anilist.login-hint-1".i18n),
        const SizedBox(height: 20),
        Text("anilist.login-hint-2".i18n, style: const TextStyle(fontSize: 13)),
        const SizedBox(height: 20),
        PlatformFilledButton(
          onPressed: _login,
          child: Text("common.login".i18n),
        ),
      ];
    }

    return [
      if (!Platform.isAndroid) ...[
        Text(
          'anilist.title'.i18n,
          style: fluent.FluentTheme.of(context).typography.subtitle,
        ),
        const SizedBox(height: 20),
      ],
      FutureBuilder(
        future: _data,
        builder: (context, snapshot) {
          final data = snapshot.data;
          if (snapshot.hasError) {
            final cached = AniListLibrarySync.shared.entries
                .where((entry) => entry.status == 'CURRENT').toList();
            return Column(
              children: [
                AniListRetry(onRetry: _refreshData),
                if (cached.isNotEmpty) ...[
                  Text('anilist.cached'.i18n),
                  AnilistHorizontalList(
                    anilistType: AnilistType.anime,
                    data: {
                      'CURRENT': [
                        for (final item in cached)
                          <String, Object?>{
                            'media': {
                              'id': item.id,
                              'title': {'userPreferred': item.title},
                              'coverImage': {'large': item.cover},
                            },
                          },
                      ],
                    },
                  ),
                ],
                if (!Platform.isAndroid)
                  PlatformButton(
                    onPressed: c.logoutAniList,
                    child: Text('common.logout'.i18n),
                  ),
              ],
            );
          }
          if (!snapshot.hasData) {
            return const Center(child: ProgressRing());
          }

          if (data == null) {
            return Center(child: Text("common.no-data".i18n));
          }

          final userData = Map<String, String>.from(data["userData"] as Map);
          final animeData = data["animeData"] as Map<dynamic, dynamic>;
          final mangaData = data["mangaData"] as Map<dynamic, dynamic>;

          return Column(
            children: [
              PlatformCard(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      ClipOval(
                        child: CacheNetWorkImagePic(
                          userData["UserAvatar"]!,
                          fit: BoxFit.fitHeight,
                          width: 64,
                          height: 64,
                        ),
                      ),
                      const SizedBox(width: 20),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            userData['User']!,
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            FlutterI18n.translate(
                              context,
                              "anilist.manga-chapter-read",
                              translationParams: {
                                "chapters": userData['MangaChapterRead']!,
                              },
                            ),
                          ),
                          Text(
                            FlutterI18n.translate(
                              context,
                              "anilist.anime-episode-watch",
                              translationParams: {
                                "episodes": userData['AnimeEpWatched']!,
                              },
                            ),
                          ),
                        ],
                      ),
                      const Spacer(),
                      if (!Platform.isAndroid)
                        PlatformButton(
                          child: Text("common.logout".i18n),
                          onPressed: () {
                            c.logoutAniList();
                          },
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              AnilistHorizontalList(
                anilistType: AnilistType.anime,
                data: animeData,
              ),
              AnilistHorizontalList(
                anilistType: AnilistType.manga,
                data: mangaData,
              ),
            ],
          );
        },
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return PlatformWidget(
      androidWidget: _buildAndroid(context),
      desktopWidget: _buildDesktop(context),
    );
  }
}
