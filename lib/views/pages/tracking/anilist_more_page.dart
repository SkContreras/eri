import 'package:dio/dio.dart';
import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:jiruhub/data/providers/anilist_provider.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/views/pages/search/search_page.dart';
import 'package:jiruhub/views/widgets/grid_item_tile.dart';
import 'package:jiruhub/views/widgets/platform_widget.dart';

import 'anilist_session.dart';

class AnilistMorePage extends StatefulWidget {
  const AnilistMorePage({super.key, required this.anilistType});
  final AnilistType anilistType;

  @override
  State<AnilistMorePage> createState() => _AnilistMorePageState();
}

class _AnilistMorePageState extends State<AnilistMorePage>
    with AniListSession<AnilistMorePage> {
  void _openWork(String title, Object? id) {
    SearchPage.openWork(
      title,
      type: widget.anilistType == AnilistType.anime
          ? ExtensionType.bangumi
          : ExtensionType.manga,
      mediaId: ExtensionListItem.readPositiveInt(id),
    );
  }

  Map<String, AnilistMediaListStatus> get anilistStatusMap => {
    for (final child in AnilistMediaListStatus.values)
      AniListProvider.mediaListStatusToTranslate(child, widget.anilistType):
          child,
  };

  String currentStatus = "CURRENT";

  String? _collectionUserToken = AniListProvider.userid.isNotEmpty
      ? AniListProvider.anilistToken
      : null;

  @override
  Future<Map<String, dynamic>> loadAniList(CancelToken cancellation) async {
    final type = widget.anilistType;
    final token = AniListProvider.anilistToken;
    if (_collectionUserToken != token || AniListProvider.userid.isEmpty) {
      await AniListProvider.getuserData(cancelToken: cancellation);
      _collectionUserToken = token;
    }
    return AniListProvider.getCollection(type, cancelToken: cancellation);
  }

  @override
  void didUpdateWidget(covariant AnilistMorePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.anilistType != widget.anilistType) changeCollection();
  }

  Widget _tile(Object? entry) {
    if (entry case {'media': final Map<Object?, Object?> media}) {
      final labels = media['title'];
      final title = labels is Map<Object?, Object?>
          ? labels['userPreferred']
          : null;
      if (title is String && title.trim().isNotEmpty) {
        final images = media['coverImage'];
        final cover = images is Map<Object?, Object?> ? images['large'] : null;
        final id = media['id'];
        return GridItemTile(
          onTap: () => _openWork(title, id),
          title: title,
          cover: cover is String ? cover : null,
        );
      }
    }
    return const SizedBox.shrink();
  }

  SliverGridDelegateWithFixedCrossAxisCount _grid(
    double width, {
    required bool mobile,
  }) => SliverGridDelegateWithFixedCrossAxisCount(
    crossAxisCount: (width ~/ (mobile ? 120 : 160)).clamp(1, 100),
    childAspectRatio: mobile ? 0.7 : 0.6,
    crossAxisSpacing: 16,
    mainAxisSpacing: 16,
  );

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
          title: Text("AniList ${'common.${widget.anilistType.name}'.i18n}"),
        ),
        body: aniListContent(
          (data) => TabBarView(
            children: [
              for (final status in anilistStatusMap.values)
                _tab(
                  data[AniListProvider.mediaListStatusToQuery(status)]
                          as List<dynamic>? ??
                      const [],
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tab(List<dynamic> entries) => LayoutBuilder(
    builder: (context, constraints) => GridView.builder(
      padding: const EdgeInsets.all(16),
      gridDelegate: _grid(constraints.maxWidth, mobile: true),
      itemCount: entries.length,
      itemBuilder: (_, index) => _tile(entries[index]),
    ),
  );

  Widget _buildDesktop(BuildContext context) {
    return aniListContent((data) {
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
                    "AniList ${'common.${widget.anilistType.name}'.i18n}",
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
                  gridDelegate: _grid(
                    constraints.crossAxisExtent,
                    mobile: false,
                  ),
                  itemCount: entries.length,
                  itemBuilder: (_, index) => _tile(entries[index]),
                );
              },
            ),
          ),
        ],
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return PlatformBuildWidget(
      androidBuilder: _buildAndroid,
      desktopBuilder: _buildDesktop,
    );
  }
}
