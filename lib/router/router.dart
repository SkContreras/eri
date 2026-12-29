import 'package:jiruhub/edition.dart';
import 'package:jiruhub/views/pages/news_page.dart';
import 'package:jiruhub/views/community/forum.dart';
import 'package:jiruhub/views/pages/downloads_page.dart';
import 'package:jiruhub/views/pages/identify_anime_page.dart';
import 'package:jiruhub/data/services/search_catalog_hint.dart';
import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:get/get.dart';
import 'package:go_router/go_router.dart';
import 'package:jiruhub/data/providers/anilist_provider.dart';
import 'package:jiruhub/data/services/discover_navigation.dart';
import 'package:jiruhub/data/services/anime_scene_playback.dart';
import 'package:jiruhub/data/services/history_playback.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/views/pages/detail_page.dart';
import 'package:jiruhub/views/pages/detail_person_page.dart';
import 'package:jiruhub/views/pages/extension/extension_page.dart';
import 'package:jiruhub/views/pages/extension/extension_repo_page.dart';
import 'package:jiruhub/views/pages/extension/extension_settings_page.dart';
import 'package:jiruhub/views/pages/favorites_page.dart';
import 'package:jiruhub/views/pages/home_page.dart';
import 'package:jiruhub/views/pages/main_page.dart';
import 'package:jiruhub/views/widgets/shell/neon_background.dart';
import 'package:jiruhub/views/widgets/shell/retained_tabs.dart';
import 'package:jiruhub/views/pages/music_library_page.dart';
import 'package:jiruhub/views/pages/search/extension_searcher_page.dart';
import 'package:jiruhub/views/pages/search/search_page.dart';
import 'package:jiruhub/views/pages/settings/settings_page.dart';
import 'package:jiruhub/views/pages/tracking/anilist_more_page.dart';
import 'package:jiruhub/views/pages/tracking/anilist_tracking_page.dart';

final rootNavigatorKey = GlobalKey<NavigatorState>();
final _shellNavigatorKey = GlobalKey<NavigatorState>();

BuildContext? get maybeCurrentContext =>
    Platform.isAndroid ? Get.context : _shellNavigatorKey.currentContext;

BuildContext get currentContext => maybeCurrentContext!;

final router = GoRouter(
  navigatorKey: rootNavigatorKey,
  routes: [
    ShellRoute(
      navigatorKey: _shellNavigatorKey,
      builder: (context, state, child) {
        // The root navigator can now skip the entire background once an
        // opaque player covers the shell, including native texture frames.
        return NeonBackground(
          child: DesktopMainPage(
            shellContext: _shellNavigatorKey.currentContext,
            state: state,
            child: child,
          ),
        );
      },
      routes: [
        GoRoute(
          path: '/',
          pageBuilder: (context, state) => desktopTabPage(state, const HomePage()),
        ),
        GoRoute(
          path: '/identify',
          pageBuilder: (context, state) => desktopTabPage(state, const IdentifyAnimePage()),
        ),
        GoRoute(
          path: '/news',
          pageBuilder: (context, state) => desktopTabPage(state, const NewsPage()),
        ),
        GoRoute(
          path: '/community',
          pageBuilder: (context, state) => desktopTabPage(state, const CommunityPage()),
        ),
        GoRoute(
          path: '/downloads',
          pageBuilder: (context, state) => desktopTabPage(state, const DownloadsPage()),
        ),
        GoRoute(
          path: '/music',
          pageBuilder: (context, state) => desktopTabPage(
            state,
            MusicLibraryPage(
              sharedTrack: state.uri.queryParameters['track'],
              sharedRequest: state.extra is int ? state.extra as int : null,
            ),
          ),
        ),
        GoRoute(
          path: '/favorites',
          pageBuilder: (context, state) {
            final type = int.tryParse(state.uri.queryParameters['type'] ?? '');
            return desktopTabPage(state, FavoritesPage(
              type: type != null && type >= 0 && type < ExtensionType.values.length
                  ? ExtensionType.values[type] : null,
            ));
          },
        ),
        GoRoute(
          path: '/search',
          pageBuilder: (context, state) {
            final target = DiscoverNavigation.searchTarget(state.uri);
            return desktopTabPage(state, SearchPage(
              initialQuery: state.uri.queryParameters['q'],
              initialType: target.type,
              initialMediaId: target.mediaId,
            ));
          },
        ),
        GoRoute(
          path: '/search_extension',
          builder: (context, state) {
            final package = state.uri.queryParameters['package'];
            if (!DiscoverNavigation.valid(package)) return Center(child: Text('search.invalid-destination'.i18n));
            return _animation(ExtensionSearcherPage(
              package: package!, keyWord: state.uri.queryParameters['keyWord'],
              initialFilters: DiscoverNavigation.sourceFilters(state.uri),
            ));
          },
        ),
        GoRoute(
          path: '/extension',
          pageBuilder: (context, state) => desktopTabPage(state, const ExtensionPage()),
        ),
        GoRoute(
          path: '/extension_settings',
          builder: (context, state) => _animation(
            ExtensionSettingsPage(
              package: state.uri.queryParameters['package']!,
            ),
          ),
        ),
        GoRoute(
          path: '/settings',
          pageBuilder: (context, state) => desktopTabPage(state, SettingsPage(
            key: ValueKey(state.uri.toString()),
            account: state.uri.queryParameters['section'] == 'account',
          )),
        ),
        GoRoute(
          path: '/settings/anilist',
          builder: (context, state) => _animation(const AniListTrackingPage()),
        ),
        GoRoute(
          path: '/settings/anilist_more',
          builder: (context, state) => _animation(
            AnilistMorePage(
              anilistType: AnilistType.values[int.parse(
                state.uri.queryParameters['type']!,
              )],
            ),
          ),
        ),
        GoRoute(
          path: '/extension_repo',
          redirect: isStoreEdition ? (_, _) => '/extension' : null,
          pageBuilder: (context, state) => desktopTabPage(state, const ExtensionRepoPage()),
        ),
        GoRoute(
          path: '/person/:id',
          builder: (context, state) {
            final id = int.tryParse(state.pathParameters['id'] ?? '');
            if (id == null || id <= 0) {
              return Center(child: Text('search.invalid-destination'.i18n));
            }
            final cast = state.extra;
            return _animation(DetailPersonPage(id: id, cast: cast is TMDBCast ? cast : null));
          },
        ),
        GoRoute(
          path: '/detail',
          builder: (context, state) {
            final package = state.uri.queryParameters['package'];
            final url = state.uri.queryParameters['url'];
            if (DiscoverNavigation.detailLocation(package, url) == null) {
              return Center(child: Text('search.invalid-destination'.i18n));
            }
            return _animation(DetailPage(url: url!, package: package!,
              key: ValueKey((state.pageKey, package, url, state.extra)),
              tag: DiscoverNavigation.detailTag(package, url),
              scenePlayback: state.extra is ScenePlaybackIntent ? state.extra as ScenePlaybackIntent : null,
              historyPlayback: state.extra is HistoryPlaybackIntent ? state.extra as HistoryPlaybackIntent : null,
              searchCatalogHint:state.extra is SearchCatalogHint?state.extra as SearchCatalogHint:null));
          },
        ),
      ],
    )
  ],
);

Widget _animation(Widget child) {
  return Animate(
    child: RepaintBoundary(child: child),
  ).moveY(
    duration: const Duration(milliseconds: 160),
    begin: 8,
    end: 0,
    curve: Curves.easeOutCubic,
  );
}
