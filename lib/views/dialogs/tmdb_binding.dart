import 'dart:async';
import 'dart:io';

import 'package:easy_refresh/easy_refresh.dart';
import 'package:flutter/material.dart';
import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:get/get.dart';
import 'package:jiruhub/controllers/binding_search_controller.dart';
import 'package:jiruhub/data/providers/tmdb_provider.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/views/widgets/grid_item_tile.dart';
import 'package:jiruhub/views/widgets/infinite_scroller.dart';
import 'package:jiruhub/views/widgets/messenger.dart';
import 'package:jiruhub/views/widgets/platform_widget.dart';
import 'package:jiruhub/views/widgets/search_appbar.dart';
import 'package:tmdb_api/tmdb_api.dart';

class TMDBBinding extends StatefulWidget {
  const TMDBBinding({super.key, required this.title});
  final String title;

  @override
  State<TMDBBinding> createState() => _TMDBBindingState();
}

class _TMDBBindingState extends State<TMDBBinding> {
  late final TextEditingController _textEditingController =
      TextEditingController(text: widget.title);
  final EasyRefreshController _easyRefreshController = EasyRefreshController();

  late final BindingSearchController<dynamic> _search;
  Future<void>? _submittedRefresh;

  @override
  void initState() {
    super.initState();
    _search = BindingSearchController<dynamic>(
      initialQuery: widget.title,
      loadPage: (query, page, token) async {
        final data = await TmdbApi.search(
          query,
          page: page,
          cancelToken: token,
        );
        return data['results'] as List<dynamic>;
      },
      onEmpty: () {
        if (!mounted) return;
        showPlatformSnackbar(
          context: context,
          content: 'common.no-more-data'.i18n,
          severity: fluent.InfoBarSeverity.warning,
        );
      },
      onError: (error) {
        if (!mounted) return;
        showPlatformSnackbar(
          context: context,
          content: error.toString(),
          severity: fluent.InfoBarSeverity.error,
        );
      },
    )..addListener(_onSearchChanged);
  }

  void _onSearchChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _onRefresh() {
    final submitted = _submittedRefresh;
    _submittedRefresh = null;
    return submitted ?? _search.refresh(_search.query);
  }

  Future<void> _onLoad() => _search.loadNext();

  void _onSearch(String keyWord) {
    // Start immediately even if InfiniteScroller is finishing an older request.
    final refresh = _search.refresh(keyWord);
    if (!Platform.isAndroid) {
      unawaited(refresh);
      return;
    }
    // Reuse even a fast response when the mobile refresh animation calls back.
    _submittedRefresh = refresh;
    unawaited(
      Future<void>.sync(
        () => _easyRefreshController.callRefresh(),
      ).whenComplete(() {
        // callRefresh completes the outward animation; the header can
        // still be returning to its trigger before onRefresh executes.
        final mode = _easyRefreshController.headerState?.mode;
        if (mode != IndicatorMode.ready &&
            identical(_submittedRefresh, refresh)) {
          _submittedRefresh = null;
        }
      }),
    );
  }

  @override
  void dispose() {
    _search.removeListener(_onSearchChanged);
    _search.dispose();
    _textEditingController.dispose();
    _easyRefreshController.dispose();
    super.dispose();
  }

  Widget _buildAndroid(BuildContext context) {
    return Scaffold(
      appBar: SearchAppBar(
        title: 'detail.modify-tmdb-binding'.i18n,
        onChanged: (value) {
          if (value.isEmpty) {
            _onSearch(value);
          }
        },
        onSubmitted: _onSearch,
        textEditingController: _textEditingController,
      ),
      body: InfiniteScroller(
        onRefresh: _onRefresh,
        easyRefreshController: _easyRefreshController,
        onLoad: _onLoad,
        enableInfiniteScroll: _search.hasMore,
        child: LayoutBuilder(
          builder: (context, constraints) => GridView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: constraints.maxWidth ~/ 120,
              childAspectRatio: 0.7,
              crossAxisSpacing: 16,
              mainAxisSpacing: 16,
            ),
            itemCount: _search.items.length,
            itemBuilder: (context, index) {
              final item = _search.items[index];
              return GridItemTile(
                title: (item['name'] ?? item['original_title']) as String,
                cover:
                    TmdbApi.getImageUrl(
                      item['poster_path'] as String,
                      size: ImageSizes.POSTER_SIZE_HIGH,
                    ) ??
                    '',
                onTap: () {
                  Get.back(
                    result: {
                      'id': item['id'],
                      'media_type': item['media_type'],
                    },
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildDesktop(BuildContext context) {
    return fluent.Card(
      padding: const EdgeInsets.all(0),
      backgroundColor: fluent.FluentTheme.of(context).micaBackgroundColor,
      child: Column(
        mainAxisSize: fluent.MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_search.isLoading)
            const SizedBox(
              height: 4,
              width: double.infinity,
              child: fluent.ProgressBar(),
            )
          else
            const SizedBox(height: 4),
          fluent.Padding(
            padding: const EdgeInsets.only(left: 16, right: 16, top: 16),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                fluent.IconButton(
                  icon: const Icon(fluent.FluentIcons.back),
                  onPressed: () {
                    router.pop();
                  },
                ),
                const SizedBox(width: 8),
                Text(
                  'detail.modify-tmdb-binding'.i18n,
                  style: fluent.FluentTheme.of(context).typography.subtitle,
                ),
                const Spacer(),
                SizedBox(
                  width: 300,
                  child: fluent.TextBox(
                    onChanged: (value) {
                      if (value.isEmpty) {
                        _onSearch(value);
                      }
                    },
                    onSubmitted: _onSearch,
                    controller: _textEditingController,
                    placeholder: 'search.hint-text'.i18n,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Expanded(
            child: InfiniteScroller(
              onRefresh: _onRefresh,
              onLoad: _onLoad,
              enableInfiniteScroll: _search.hasMore,
              child: LayoutBuilder(
                builder: ((context, constraints) => GridView.builder(
                  padding: const EdgeInsets.all(16),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: constraints.maxWidth ~/ 160,
                    childAspectRatio: 0.6,
                    crossAxisSpacing: 16,
                    mainAxisSpacing: 16,
                  ),
                  itemCount: _search.items.length,
                  itemBuilder: (context, index) {
                    final item = _search.items[index];
                    return GridItemTile(
                      title: (item['name'] ?? item['original_title']) as String,
                      cover:
                          TmdbApi.getImageUrl(
                            item['poster_path'] as String,
                            size: ImageSizes.POSTER_SIZE_HIGH,
                          ) ??
                          '',
                      onTap: () {
                        router.pop({
                          'id': item['id'],
                          'media_type': item['media_type'],
                        });
                      },
                    );
                  },
                )),
              ),
            ),
          ),
        ],
      ),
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
