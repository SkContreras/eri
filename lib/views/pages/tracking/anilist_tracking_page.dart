import 'dart:io';
import 'package:jiruhub/data/services/anilist_library_sync.dart';

import 'package:dio/dio.dart';
import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:flutter_i18n/flutter_i18n.dart';
import 'package:get/get.dart';
import 'package:jiruhub/data/providers/anilist_provider.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/views/dialogs/anilist_login_dialog.dart';
import 'package:jiruhub/views/widgets/anilist_horizontal_list.dart';
import 'package:jiruhub/views/widgets/button.dart';
import 'package:jiruhub/views/widgets/cache_network_image.dart';
import 'package:jiruhub/views/widgets/card.dart';
import 'package:jiruhub/views/widgets/platform_widget.dart';

import 'anilist_session.dart';

class AniListTrackingPage extends StatefulWidget {
  const AniListTrackingPage({super.key});

  @override
  State<AniListTrackingPage> createState() => _AniListTrackingPageState();
}

class _AniListTrackingPageState extends State<AniListTrackingPage>
    with AniListSession<AniListTrackingPage> {
  @override
  Future<Map<String, dynamic>> loadAniList(CancelToken cancellation) =>
      tracking.initAnilistData(cancelToken: cancellation);

  Future<void> _login() => linkAniList(context, tracking);

  @override
  Widget aniListError() {
    final cached = AniListLibrarySync.shared.entries
        .where((entry) => entry.status == 'CURRENT').toList();
    return Column(
      children: [
        super.aniListError(),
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
            onPressed: tracking.logoutAniList,
            child: Text('common.logout'.i18n),
          ),
      ],
    );
  }

  Widget _buildAndroid(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('anilist.title'.i18n),
        actions: [
          Obx(() {
            if (!tracking.anilistIsLogin.value) {
              return const SizedBox.shrink();
            }
            return PopupMenuButton<String>(
              itemBuilder: (context) {
                return [
                  PopupMenuItem<String>(
                    child: Text("common.logout".i18n),
                    onTap: () {
                      tracking.logoutAniList();
                    },
                  ),
                ];
              },
            );
          }),
        ],
      ),
      body: Obx(() {
        final isLogin = tracking.anilistIsLogin.value;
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
      final isLogin = tracking.anilistIsLogin.value;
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
    if (!tracking.anilistIsLogin.value) {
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
      aniListContent((data) {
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
                          tracking.logoutAniList();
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
      }),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return PlatformBuildWidget(
      androidBuilder: _buildAndroid,
      desktopBuilder: _buildDesktop,
    );
  }
}
