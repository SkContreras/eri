import 'dart:async';
import 'dart:io';

import 'package:easy_refresh/easy_refresh.dart';
import 'package:flutter/material.dart';
import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:get/get.dart';
import 'package:jiruhub/controllers/binding_search_controller.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/views/widgets/button.dart';
import 'package:jiruhub/views/widgets/grid_item_tile.dart';
import 'package:jiruhub/views/widgets/infinite_scroller.dart';
import 'package:jiruhub/views/widgets/messenger.dart';
import 'package:jiruhub/views/widgets/platform_widget.dart';
import 'package:jiruhub/views/widgets/search_appbar.dart';

/// An option owns only the fields needed for the grid and returned selection.
class BindingChoice {
  const BindingChoice(this.id, this.title, {this.cover, this.mediaType});
  final int id;
  final String title;
  final String? cover, mediaType;

  Map<String, dynamic> get selection => {
    'id': id,
    if (mediaType != null) 'media_type': mediaType,
  };

  static String? text(Object? value) =>
      value is String && value.trim().isNotEmpty ? value.trim() : null;
}

class BindingSearchDialog extends StatefulWidget {
  const BindingSearchDialog({
    super.key,
    required this.initialQuery,
    required this.heading,
    required this.loadPage,
  });
  final String initialQuery, heading;
  final BindingPageLoader<BindingChoice> loadPage;

  @override
  State<BindingSearchDialog> createState() => _BindingSearchDialogState();
}

class _BindingSearchDialogState extends State<BindingSearchDialog> {
  late final TextEditingController _textEditingController =
      TextEditingController(text: widget.initialQuery);
  final EasyRefreshController _easyRefreshController = EasyRefreshController();

  late final BindingSearchController<BindingChoice> _search;
  Future<void>? _submittedRefresh;

  @override
  void initState() {
    super.initState();
    _search = BindingSearchController<BindingChoice>(
      initialQuery: widget.initialQuery,
      loadPage: widget.loadPage,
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
    if (!Platform.isAndroid || keyWord.trim().isEmpty) {
      _submittedRefresh = null;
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
        if (!mounted) return;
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

  void _onChanged(String value) {
    if (value.isEmpty) _onSearch('');
  }

  Widget _results({required bool mobile}) => InfiniteScroller(
    onRefresh: _onRefresh,
    easyRefreshController: mobile ? _easyRefreshController : null,
    onLoad: _onLoad,
    enableInfiniteScroll: _search.hasMore,
    child: LayoutBuilder(
      builder: (context, constraints) {
        // A mixed TMDB page can contain only people. Let the user continue
        // without a scrollable grid or an unbounded chain of automatic calls.
        if (_search.items.isEmpty && _search.hasMore && !_search.isLoading) {
          return Center(
            child: PlatformButton(
              key: const ValueKey('binding-load-more'),
              onPressed: _onLoad,
              child: Text('search.more'.i18n),
            ),
          );
        }
        final columns = constraints.maxWidth ~/ (mobile ? 120 : 160);
        return GridView.builder(
          padding: EdgeInsets.symmetric(
            horizontal: 16,
            vertical: mobile ? 0 : 16,
          ),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns < 1 ? 1 : columns,
            childAspectRatio: mobile ? 0.7 : 0.6,
            crossAxisSpacing: 16,
            mainAxisSpacing: 16,
          ),
          itemCount: _search.items.length,
          itemBuilder: (context, index) {
            final item = _search.items[index];
            return GridItemTile(
              title: item.title,
              cover: item.cover,
              onTap: () {
                if (mobile) {
                  Get.back(result: item.selection);
                } else {
                  router.pop(item.selection);
                }
              },
            );
          },
        );
      },
    ),
  );

  Widget _buildAndroid(BuildContext context) => Scaffold(
    appBar: SearchAppBar(
      title: widget.heading.i18n,
      onChanged: _onChanged,
      onSubmitted: _onSearch,
      textEditingController: _textEditingController,
    ),
    body: _results(mobile: true),
  );

  Widget _buildDesktop(BuildContext context) {
    final theme = fluent.FluentTheme.of(context);
    return fluent.Card(
      padding: EdgeInsets.zero,
      backgroundColor: theme.micaBackgroundColor,
      child: Column(
        children: [
          SizedBox(
            height: 4,
            width: double.infinity,
            child: _search.isLoading ? const fluent.ProgressBar() : null,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: Row(
              children: [
                fluent.IconButton(
                  icon: const Icon(fluent.FluentIcons.back),
                  onPressed: () => router.pop(),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    widget.heading.i18n,
                    overflow: TextOverflow.ellipsis,
                    style: theme.typography.subtitle,
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  flex: 2,
                  child: Align(
                    alignment: Alignment.centerRight,
                    heightFactor: 1,
                    child: SizedBox(
                      width: 300,
                      child: fluent.TextBox(
                        onChanged: _onChanged,
                        onSubmitted: _onSearch,
                        controller: _textEditingController,
                        placeholder: 'search.hint-text'.i18n,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Expanded(child: _results(mobile: false)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PlatformBuildWidget(
    androidBuilder: _buildAndroid,
    desktopBuilder: _buildDesktop,
  );
}
