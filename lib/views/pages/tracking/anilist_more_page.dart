import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/controllers/tracking_page_controller.dart';
import 'package:jiruhub/data/providers/anilist_provider.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/layout.dart';
import 'package:jiruhub/views/pages/search/search_page.dart';
import 'package:jiruhub/views/widgets/platform_widget.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/search_controller.dart';
import 'package:jiruhub/views/widgets/grid_item_tile.dart';
import 'package:jiruhub/views/widgets/progress.dart';

class AnilistMorePage extends StatefulWidget {
  const AnilistMorePage({super.key, required this.anilistType});
  final AnilistType anilistType;

  @override
  State<AnilistMorePage> createState() => _AnilistMorePageState();
}

class _AnilistMorePageState extends State<AnilistMorePage> {
  Map<String, AnilistMediaListStatus> get anilistStatusMap => {
    for (final child in AnilistMediaListStatus.values)
      AniListProvider.mediaListStatusToTranslate(child, widget.anilistType):
          child,
  };

  String currentStatus = "CURRENT";

  late Future<Map<String, dynamic>> _data;
  CancelToken? _loadCancellation;
  final _tracking = Get.put(TrackingPageController());
  late final Worker _loginWorker;
  late final StreamSubscription<BoxEvent> _tokenChanges;
  (bool, String)? _loadedSession;
  String? _collectionUserToken;

  @override
  void initState() {
    super.initState();
    if (AniListProvider.userid.isNotEmpty) {
      _collectionUserToken = AniListProvider.anilistToken;
    }
    _loadData();
    _loginWorker = ever(_tracking.anilistIsLogin, (_) => _authChanged());
    _tokenChanges = JiruHubStorage.settings
        .watch(key: SettingKey.aniListToken)
        .listen((_) => _authChanged());
    AniListProvider.collectionChanges.addListener(_refreshData);
  }

  void _loadData() {
    _loadCancellation?.cancel('AniList collection changed');
    _loadedSession = (
      _tracking.anilistIsLogin.value,
      AniListProvider.anilistToken,
    );
    if (!_tracking.anilistIsLogin.value) {
      _loadCancellation = null;
      _data = Future.value(<String, dynamic>{});
      return;
    }
    _loadCancellation = CancelToken();
    _data = _loadCollection(
      widget.anilistType,
      _loadCancellation!,
      AniListProvider.anilistToken,
    );
  }

  Future<Map<String, dynamic>> _loadCollection(
    AnilistType type,
    CancelToken cancellation,
    String sessionToken,
  ) async {
    if (_collectionUserToken != sessionToken) {
      await AniListProvider.getuserData(cancelToken: cancellation);
      _collectionUserToken = sessionToken;
    }
    return AniListProvider.getCollection(type, cancelToken: cancellation);
  }

  void _refreshData() {
    if (mounted) setState(_loadData);
  }

  void _authChanged() {
    if (_loadedSession !=
        (_tracking.anilistIsLogin.value, AniListProvider.anilistToken)) {
      _collectionUserToken = null;
      _refreshData();
    }
  }

  @override
  void didUpdateWidget(covariant AnilistMorePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.anilistType != widget.anilistType) _loadData();
  }

  @override
  void dispose() {
    _loginWorker.dispose();
    _tokenChanges.cancel();
    AniListProvider.collectionChanges.removeListener(_refreshData);
    _loadCancellation?.cancel('AniList collection page closed');
    super.dispose();
  }

  Widget _buildAndroid(BuildContext context) {
    final List<Tab> tabs = [
      for (final child in anilistStatusMap.keys) Tab(text: child),
    ];
    return DefaultTabController(
      length: tabs.length,
      child: Scaffold(
        appBar: AppBar(
          bottom: TabBar(
            isScrollable: true,
            tabs: tabs,
            indicatorSize: TabBarIndicatorSize.label,
          ),
          title: Text(
            "AniList ${'common.${widget.anilistType.toString().split(".")[1]}'.i18n}",
          ),
        ),
        body: FutureBuilder(
          future: _data,
          builder: (context, snapshot) {
            final data = snapshot.data;
            if (snapshot.hasError) {
              return Center(child: Text(snapshot.error.toString()));
            }
            if (!snapshot.hasData) {
              return const Center(child: ProgressRing());
            }

            if (data == null) {
              return const Center(child: Text("No data"));
            }

            return TabBarView(
              children: anilistStatusMap.values.map(((e) {
                final status = AniListProvider.mediaListStatusToQuery(
                  e,
                  firstLetterUpperCase: true,
                );
                final entries = (data[status] as List<dynamic>?) ?? const [];
                return GridView.builder(
                  padding: const EdgeInsets.all(16),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: LayoutUtils.width ~/ 120,
                    childAspectRatio: 0.7,
                    crossAxisSpacing: 16,
                    mainAxisSpacing: 16,
                  ),
                  itemCount: entries.length,
                  itemBuilder: (context, index) {
                    final item = entries[index]["media"];
                    final title = item["title"]["userPreferred"] as String;
                    final cover = item["coverImage"]["large"] as String?;
                    return GridItemTile(
                      onTap: () {
                        if (Platform.isAndroid) {
                          Get.to(() => const SearchPage());
                        } else {
                          router.push("/search");
                        }
                        final c = Get.put(SearchPageController());
                        c.search.value = title;
                      },
                      title: title,
                      cover: cover,
                    );
                  },
                );
              })).toList(),
            );
          },
        ),
      ),
    );
  }

  Widget _buildDesktop(BuildContext context) {
    return FutureBuilder(
      future: _data,
      builder: (context, snapshot) {
        final data = snapshot.data;
        if (snapshot.hasError) {
          return Center(child: Text(snapshot.error.toString()));
        }
        if (!snapshot.hasData) {
          return const Center(child: ProgressRing());
        }

        if (data == null) {
          return const Center(child: Text("No data"));
        }

        final entries = (data[currentStatus] as List<dynamic>?) ?? const [];

        return CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(30, 20, 30, 0),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "AniList ${'common.${widget.anilistType.toString().split(".")[1]}'.i18n}",
                      style: fluent.FluentTheme.of(context).typography.subtitle,
                    ),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        for (final child in anilistStatusMap.entries) ...[
                          fluent.ToggleButton(
                            checked:
                                currentStatus ==
                                AniListProvider.mediaListStatusToQuery(
                                  child.value,
                                ),
                            onChanged: (value) {
                              setState(() {
                                currentStatus =
                                    AniListProvider.mediaListStatusToQuery(
                                      child.value,
                                    );
                              });
                            },
                            child: Text(child.key),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 20),
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(30, 0, 30, 20),
              sliver: SliverLayoutBuilder(
                builder: (context, constraints) {
                  return SliverGrid.builder(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: (constraints.crossAxisExtent ~/ 160)
                          .clamp(1, 100),
                      childAspectRatio: 0.6,
                      crossAxisSpacing: 16,
                      mainAxisSpacing: 16,
                    ),
                    itemCount: entries.length,
                    itemBuilder: (context, index) {
                      final item = entries[index]["media"];
                      final title = item["title"]["userPreferred"] as String;
                      final cover = item["coverImage"]["large"] as String?;
                      return GridItemTile(
                        onTap: () {
                          if (Platform.isAndroid) {
                            Get.to(() => const SearchPage());
                          } else {
                            router.push("/search");
                          }
                          final c = Get.put(SearchPageController());
                          c.search.value = title;
                        },
                        title: title,
                        cover: cover,
                      );
                    },
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return PlatformBuildWidget(
      androidBuilder: _buildAndroid,
      desktopBuilder: _buildDesktop,
    );
  }
}
