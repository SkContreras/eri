import 'dart:async';
import 'dart:io';

import 'package:easy_refresh/easy_refresh.dart';
import 'package:flutter/material.dart';
import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:get/get.dart';
import 'package:jiruhub/controllers/binding_search_controller.dart';
import 'package:jiruhub/data/providers/anilist_provider.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/views/widgets/grid_item_tile.dart';
import 'package:jiruhub/views/widgets/infinite_scroller.dart';
import 'package:jiruhub/views/widgets/messenger.dart';
import 'package:jiruhub/views/widgets/platform_widget.dart';
import 'package:jiruhub/views/widgets/search_appbar.dart';

class AnilistBindingDialog extends StatefulWidget {
  const AnilistBindingDialog({
    super.key,
    required this.title,
    required this.type,
  });
  final String title;
  final AnilistType type;

  @override
  State<AnilistBindingDialog> createState() => _AnilistBindingDialogState();
}

class _AnilistBindingDialogState extends State<AnilistBindingDialog> {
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
      loadPage: (query, page, token) => AniListProvider.mediaQuerypage(
        searchString: query,
        type: widget.type,
        page: page,
        cancelToken: token,
      ),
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
        title: 'Anilist binding'.i18n,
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
              final title =
                  (item["title"]["userPreferred"] ?? "None") as String;
              final cover = item["coverImage"]["large"] as String?;
              return GridItemTile(
                title: title,
                cover: cover,
                onTap: () {
                  Get.back(result: {'id': item['id']});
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
                  'Anilist binding'.i18n,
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
                    final title =
                        (item["title"]["userPreferred"] ?? "None") as String;
                    final cover = item["coverImage"]["large"] as String?;
                    return GridItemTile(
                      title: title,
                      cover: cover,
                      onTap: () {
                        router.pop({'id': item['id']});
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
