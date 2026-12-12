import 'package:jiruhub/views/pages/extension/extension_web_page.dart';
import 'package:jiruhub/services/media/episode_engines.dart';
import 'dart:async';
import 'dart:io';

import 'package:easy_refresh/easy_refresh.dart';
import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'package:jiruhub/data/services/search_catalog_hint.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/discover_filters.dart';
import 'package:jiruhub/data/services/discover_pagination.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/views/widgets/button.dart';
import 'package:jiruhub/views/widgets/extension_item_card.dart';
import 'package:jiruhub/views/widgets/infinite_scroller.dart';
import 'package:jiruhub/views/widgets/platform_widget.dart';
import 'package:jiruhub/views/widgets/search_appbar.dart';

class ExtensionSearcherPage extends fluent.StatefulWidget {
  const ExtensionSearcherPage({
    super.key,
    required this.package,
    this.keyWord,
    this.initialFilters = const {},
  });
  final String package;
  final String? keyWord;
  final Map<String, List<String>> initialFilters;

  @override
  fluent.State<ExtensionSearcherPage> createState() =>
      _ExtensionSearcherPageState();
}

class _ExtensionSearcherPageState extends fluent.State<ExtensionSearcherPage> {
  ExtensionService? _currentRuntime;
  ExtensionService get _runtime => _currentRuntime!;
  StreamSubscription<dynamic>? _accessSubscription;
  int _accessGeneration = 0;
  int _queryGeneration = 0;
  DiscoverCancellation _queryRequest = DiscoverCancellation();
  DiscoverCancellation _filterRequest = DiscoverCancellation();
  bool _pagePending = false;
  bool _pageFailed = false;
  bool _initializing = false;
  bool _initialFiltersUsed = false;
  int _noProgress = 0;
  DiscoverPageEnd? _end;
  bool get _hasMore => _end == null;
  final _scroll = ScrollController();

  void _invalidateQuery() {
    ++_queryGeneration;
    _queryRequest.cancel();
    _queryRequest = DiscoverCancellation();
    _pagePending = false;
  }
  bool get _allowed => SearchSourceAccess.canOpen(widget.package);
  bool _currentAccess(int generation) => mounted && generation == _accessGeneration &&
      _allowed && _currentRuntime != null &&
      identical(_currentRuntime, ExtensionUtils.runtimes[widget.package]);
  late String _keyWord = widget.keyWord ?? '';
  final List<ExtensionListItem> _data = [];
  int _page = 1;
  bool _isLoading = true;
  final EasyRefreshController _easyRefreshController = EasyRefreshController();
  Map<String, ExtensionFilter>? _filters;
  // 初始化一开始选择的选项
  Map<String, List<String>> _selectedFilters = {};

  late final _textEditingController = TextEditingController(text: _keyWord);

  @override
  void initState() {
    super.initState();
    _accessSubscription = JiruHubStorage.settings.watch(key: SettingKey.enableNSFW)
        .listen((_) => _syncRuntime());
    ExtensionUtils.runtimeChanges.addListener(_syncRuntime);
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncRuntime();
    });
  }

  void _syncRuntime() {
    if (!mounted) return;
    final runtime = _allowed ? ExtensionUtils.runtimes[widget.package] : null;
    if (identical(runtime, _currentRuntime)) {
      if (runtime == null && _isLoading) setState(() => _isLoading = false);
      return;
    }
    ++_accessGeneration;
    _invalidateQuery();
    _filterRequest.cancel();
    _filterRequest = DiscoverCancellation();
    setState(() {
      _currentRuntime = runtime;
      _initializing = runtime != null;
      _isLoading = runtime != null;
      _data.clear();
      _pageFailed = false;
      _page = 1;
      _noProgress = 0;
      _end = null;
      _filters = null;
      _selectedFilters = {};
    });
    if (runtime != null) unawaited(_initialize());
  }

  Future<void> _initialize() async {
    final generation = _accessGeneration;
    final runtime = _runtime;
    final initial = !_initialFiltersUsed && runtime.extension.discoverFilters
        ? widget.initialFilters
        : const <String, List<String>>{};
    if (initial.isEmpty) {
      setState(() => _initializing = false);
      await _onRefresh();
      if (!_currentAccess(generation)) return;
    }
    Map<String, ExtensionFilter> filters = {};
    try {
      filters = await DiscoverRequestScheduler.shared.schedule(
        runtime, _filterRequest, () => runtime.createFilter(), background: initial.isEmpty);
    } catch (_) {
      // A legacy source may not implement filters. Browsing remains available.
    }
    if (!_currentAccess(generation)) return;
    _initialFiltersUsed = true;
    setState(() {
      _filters = filters.isEmpty ? null : filters;
      for (final entry in initial.entries) {
        if ((entry.key == 'genre' || entry.key == 'year') && entry.value.length == 1 &&
            DiscoverFilters.validField(filters[entry.key]) &&
            filters[entry.key]!.options.containsKey(entry.value.single)) {
          _selectedFilters[entry.key] = List.of(entry.value);
        }
      }
      _initializing = false;
    });
    if (initial.isNotEmpty) await _onRefresh();
  }

  @override
  void dispose() {
    ++_accessGeneration;
    _queryRequest.cancel();
    _filterRequest.cancel();
    _accessSubscription?.cancel();
    ExtensionUtils.runtimeChanges.removeListener(_syncRuntime);
    _textEditingController.dispose();
    _scroll.dispose();
    _easyRefreshController.dispose();
    super.dispose();
  }

  Future<void> _onRefresh() async {
    if (!_currentAccess(_accessGeneration) || _initializing) return;
    _invalidateQuery();
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _page = 1;
      _noProgress = 0;
      _end = null;
      _pageFailed = false;
      _data.clear();
    });
    await _onLoad();
  }

  Future<void> _onLoad() async {
    if (!_currentAccess(_accessGeneration) || _initializing || _pagePending || !_hasMore) return;
    final access = _accessGeneration;
    final queryGeneration = _queryGeneration;
    final request = _queryRequest;
    final runtime = _runtime;
    final keyword = _keyWord.trim();
    final page = _page;
    final filters = {
      for (final entry in _selectedFilters.entries)
        if (!runtime.extension.discoverFilters ||
            entry.value.any((value) => value != DiscoverFilters.neutral))
          entry.key: List<String>.of(entry.value),
    };
    bool current() => _currentAccess(access) &&
        queryGeneration == _queryGeneration && !request.cancelled;
    setState(() {
      _pagePending = true;
      _pageFailed = false;
      _isLoading = true;
    });
    try {
      final data = await DiscoverRequestScheduler.shared.schedule(runtime, request,
        () => keyword.isEmpty && filters.isEmpty
            ? runtime.latest(page) : runtime.search(keyword, page, filter: filters));
      if (!current()) return;
      final advance = DiscoverPagination.advance(_data, data,
        page: page, noProgress: _noProgress, limit: DiscoverPagination.maxIndividualItems);
      _data..clear()..addAll(advance.items);
      _page = advance.page + 1;
      _noProgress = advance.noProgress;
      _end = advance.end;
    } catch (_) {
      if (!current()) return;
      // Preserve the page number and previously loaded results for retry.
      _pageFailed = true;
    } finally {
      if (current()) {
        setState(() {
          _pagePending = false;
          _isLoading = false;
        });
      }
    }
  }

  void _onSearch(String keyWord) {
    if (!_currentAccess(_accessGeneration)) return;
    final normalized = keyWord.trim();
    if (normalized == _keyWord && !_pageFailed) return;
    _keyWord = normalized;
    unawaited(_onRefresh());
  }

  Future<void> _onFilter(BuildContext context) async {
    if (!_currentAccess(_accessGeneration) || _initializing || _filters == null) return;
    final generation = _accessGeneration;
    var draftSchema = Map<String, ExtensionFilter>.of(_filters!);
    var draft = {
      for (final entry in draftSchema.entries)
        if (entry.value.options.containsKey(entry.value.defaultOption))
          entry.key: [entry.value.defaultOption],
      ...DiscoverFilters.copy(_selectedFilters),
    };
    var dialogOpen = true;
    final ready = ValueNotifier<bool>(true);
    final filterWidget = _ExtensionFilterWidget(
      runtime: _runtime,
      accessRequest: _filterRequest,
      canUse: () => _currentAccess(generation),
      filters: draftSchema,
      selectedFilters: draft,
      onPendingChanged: (pending) {
        if (dialogOpen) ready.value = !pending && _currentAccess(generation);
      },
      onSelectFilter: (selected, filters) {
        if (!dialogOpen || !_currentAccess(generation)) return;
        draft = DiscoverFilters.copy(selected);
        draftSchema = Map.of(filters);
      },
    );
    void confirm(BuildContext dialogContext) {
      if (ready.value && _currentAccess(generation)) Navigator.of(dialogContext).pop(true);
    }

    bool? confirmed;
    try {
      if (Platform.isAndroid) {
        confirmed = await showModalBottomSheet<bool>(
          context: context,
          builder: (dialogContext) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: Row(children: [
                  TextButton(onPressed: () => Navigator.of(dialogContext).pop(false),
                    child: Text('common.cancel'.i18n)),
                  const Spacer(),
                  ValueListenableBuilder<bool>(valueListenable: ready, builder: (_, enabled, child) =>
                    FilledButton(onPressed: enabled ? () => confirm(dialogContext) : null,
                      child: Text('common.confirm'.i18n))),
                ])),
              const Divider(),
              Expanded(child: Padding(padding: const EdgeInsets.all(16), child: filterWidget)),
            ],
          ),
        );
      } else {
        confirmed = await fluent.showDialog<bool>(
          context: context,
          builder: (dialogContext) => fluent.ContentDialog(
            title: Text('search.filter'.i18n),
            content: filterWidget,
            actions: [
              fluent.Button(onPressed: () => Navigator.of(dialogContext).pop(false),
                child: Text('common.cancel'.i18n)),
              ValueListenableBuilder<bool>(valueListenable: ready, builder: (_, enabled, child) =>
                fluent.FilledButton(onPressed: enabled ? () => confirm(dialogContext) : null,
                  child: Text('common.confirm'.i18n))),
            ],
          ),
        );
      }
    } finally {
      dialogOpen = false;
      ready.dispose();
    }
    if (confirmed != true || !_currentAccess(generation)) return;
    setState(() {
      _selectedFilters = DiscoverFilters.copy(draft);
      _filters = draftSchema.isEmpty ? null : draftSchema;
    });
    await _onRefresh();
  }

  Widget _pageStatus() {
    if (_initializing || _pagePending) return const LinearProgressIndicator(minHeight: 2);
    if (_pageFailed) {
      return Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
        Text('search.unavailable'.i18n),
        TextButton(onPressed: _onLoad, child: Text('search.retry'.i18n)),
      ]);
    }
    if (_end == DiscoverPageEnd.memoryLimit) {
      return Padding(padding: const EdgeInsets.all(8), child: Text('search.result-limit'.i18n));
    }
    if (_end == DiscoverPageEnd.repeatedPages) {
      return Padding(padding: const EdgeInsets.all(8), child: Text('search.repeat-page-limit'.i18n));
    }
    if (!_hasMore) {
      return Padding(padding: const EdgeInsets.all(8), child: Text(
        (_data.isEmpty ? 'common.no-result' : 'common.no-more-data').i18n));
    }
    return Align(alignment: Alignment.centerRight, child: TextButton(
      onPressed: _onLoad, child: Text('search.more'.i18n)));
  }

  Widget _buildAndroid(BuildContext context) {
    return Scaffold(
      appBar: SearchAppBar(
        title: _runtime.extension.name,
        textEditingController: _textEditingController,
        onChanged: (value) {
          if (value.isEmpty) {
            _onSearch(value);
          }
        },
        onSubmitted: _onSearch,
        actions: [
          if (_filters != null)
            IconButton(
              icon: const Icon(Icons.filter_alt_rounded),
              onPressed: () => _onFilter(context),
            ),
        ],
      ),
      body: Column(children: [
        _pageStatus(),
        Expanded(child: InfiniteScroller(
        onRefresh: _onRefresh,
        onLoad: _onLoad,
        refreshOnStart: false,
        enableInfiniteScroll: !_initializing && _hasMore && !_pageFailed,
        easyRefreshController: _easyRefreshController,
        child: LayoutBuilder(
          builder: (context, constraints) => GridView.builder(
            controller: _scroll,
            cacheExtent: 220,
            addAutomaticKeepAlives: false,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: (constraints.maxWidth ~/ 120).clamp(1, 20).toInt(),
              childAspectRatio: 0.7,
              crossAxisSpacing: 16,
              mainAxisSpacing: 16,
            ),
            itemCount: _data.length,
            itemBuilder: (context, index) {
              final item = _data[index];
              return ExtensionItemCard(
                key: ValueKey((widget.package, item.url)),
                thumbnail: true,
                title: item.title,
                url: item.url,
                package: widget.package,
                canOpen: () => _currentAccess(_accessGeneration) && _data.any((row) => row.url == item.url),
                cover: item.cover,
                update: item.update,
                headers: item.headers,
                catalogHint: SearchCatalogHint.fromSource(source: _runtime.extension, item: item),
              );
            },
          ),
        ),
      )),
      ]),
    );
  }

  Widget _buildDesktop(BuildContext context) {
    final suffix = Row(mainAxisSize: MainAxisSize.min, children: [
      Padding(
        padding: const EdgeInsetsDirectional.only(start: 2.0),
        child: fluent.IconButton(
          icon: const Icon(fluent.FluentIcons.chrome_close, size: 9.0),
          onPressed: () {
            _textEditingController.clear();
            _onSearch("");
          },
        ),
      ),
    ]);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_isLoading)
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
            children: [
              Expanded(
                flex: 2,
                child: Text(
                  _runtime.extension.name,
                  style: fluent.FluentTheme.of(context).typography.subtitle,
                ),
              ),
              const Spacer(),
              if (EpisodeEngines.supported && extensionDocument(_runtime.extension.webSite) != null)
                fluent.Tooltip(
                  message: Localizations.localeOf(context).languageCode == 'es'
                      ? 'Abrir catálogo web' : 'Open web catalog',
                  child: fluent.IconButton(
                    icon: const Icon(Icons.public),
                    onPressed: () {
                      if (_currentAccess(_accessGeneration)) {
                        openExtensionWeb(context, widget.package, query: _keyWord);
                      }
                    },
                  ),
                ),
              if (_filters != null)
                fluent.IconButton(
                  icon: const Icon(fluent.FluentIcons.filter),
                  onPressed: () => _onFilter(context),
                ),
              const SizedBox(width: 8),
              Flexible(
                flex: 3,
                child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 300),
                child: fluent.TextBox(
                  controller: _textEditingController,
                  onChanged: (value) {
                    if (value.isEmpty) {
                      _onSearch(value);
                    }
                  },
                  suffix: suffix,
                  suffixMode: fluent.OverlayVisibilityMode.editing,
                  onSubmitted: _onSearch,
                  placeholder: 'search.hint-text'.i18n,
                )),
              )
            ],
          ),
        ),
        const SizedBox(height: 16),
        _pageStatus(),
        Expanded(
          child: InfiniteScroller(
            onRefresh: _onRefresh,
            onLoad: _onLoad,
            refreshOnStart: false,
            enableInfiniteScroll: !_initializing && _hasMore && !_pageFailed,
            child: LayoutBuilder(
              builder: ((context, constraints) => GridView.builder(
                    controller: _scroll,
            cacheExtent: 220,
            addAutomaticKeepAlives: false,
                    padding: const EdgeInsets.all(16),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: (constraints.maxWidth ~/ 160).clamp(1, 20).toInt(),
                      childAspectRatio: 0.6,
                      crossAxisSpacing: 16,
                      mainAxisSpacing: 16,
                    ),
                    itemCount: _data.length,
                    itemBuilder: (context, index) {
                      final item = _data[index];
                      return ExtensionItemCard(
                key: ValueKey((widget.package, item.url)),
                thumbnail: true,
                        title: item.title,
                        url: item.url,
                        package: widget.package,
                        canOpen: () => _currentAccess(_accessGeneration) && _data.any((row) => row.url == item.url),
                        cover: item.cover,
                        update: item.update,
                        headers: item.headers,
                        catalogHint: SearchCatalogHint.fromSource(source: _runtime.extension, item: item),
                      );
                    },
                  )),
            ),
          ),
        )
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final runtime = ExtensionUtils.runtimes[widget.package];
    if (runtime == null) {
      final extensionMissing = Text("${'common.extension-missing'.i18n}: ${widget.package}");
      return PlatformWidget(
        androidWidget: Scaffold(
          body: extensionMissing,
        ),
        desktopWidget: Center(
          child: extensionMissing,
        ),
      );
    }
    if (!_allowed) {
      final blocked = Center(child: Text('search.source-blocked'.i18n));
      return PlatformWidget(androidWidget: Scaffold(body: blocked), desktopWidget: blocked);
    }
    if (!identical(runtime, _currentRuntime)) {
      return const Center(child: CircularProgressIndicator());
    }
    return PlatformBuildWidget(
      androidBuilder: _buildAndroid,
      desktopBuilder: _buildDesktop,
    );
  }
}

class _ExtensionFilterWidget extends StatefulWidget {
  const _ExtensionFilterWidget({
    required this.runtime,
    required this.accessRequest,
    required this.canUse,
    required this.selectedFilters,
    required this.onSelectFilter,
    required this.onPendingChanged,
    required this.filters,
  });
  final ExtensionService runtime;
  final DiscoverCancellation accessRequest;
  final bool Function() canUse;
  final Map<String, ExtensionFilter> filters;
  final Map<String, List<String>> selectedFilters;
  final ValueChanged<bool> onPendingChanged;
  final Function(
    Map<String, List<String>> selectedFilters,
    Map<String, ExtensionFilter> filters,
  ) onSelectFilter;

  @override
  State<_ExtensionFilterWidget> createState() => _ExtensionFilterWidgetState();
}

class _ExtensionFilterWidgetState extends State<_ExtensionFilterWidget> {
  late final ExtensionService _runtime = widget.runtime;
  late Map<String, ExtensionFilter> _filters = widget.filters;
  // 初始化一开始选择的选项
  late Map<String, List<String>> _selectedFilters = {
    for (final entry in widget.selectedFilters.entries) entry.key: List<String>.of(entry.value),
  };
  final _request = DiscoverCancellation();
  late final void Function() _detach;
  bool _pending = false, _failed = false;

  @override
  void initState() {
    super.initState();
    _detach = widget.accessRequest.onCancel((reason) {
      _request.cancel(reason);
      if (mounted) {
        widget.onPendingChanged(true);
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _detach();
    _request.cancel();
    super.dispose();
  }

  Future<void> _onSelectFilter(String key, String value) async {
    if (_pending || _request.cancelled || !widget.canUse()) return;
    final filter = _filters[key];
    if (filter == null || filter.max <= 0) return;
    final selected = {
      for (final entry in _selectedFilters.entries) entry.key: List<String>.of(entry.value),
    };
    final values = selected.putIfAbsent(key, () => <String>[]);
    if (values.contains(value)) {
      if (values.length <= filter.min) return;
      values.remove(value);
    } else {
      if (values.length >= filter.max) values.removeAt(0);
      values.add(value);
    }
    setState(() { _pending = true; _failed = false; });
    widget.onPendingChanged(true);
    try {
      final filters = await DiscoverRequestScheduler.shared.schedule(
        _runtime, _request, () => _runtime.createFilter(filter: selected));
      if (!mounted || _request.cancelled || !widget.canUse()) return;
      selected.removeWhere((key, _) => !filters.containsKey(key));
      for (final entry in filters.entries) {
        final values = selected.putIfAbsent(entry.key, () => <String>[]);
        values.removeWhere((value) => !entry.value.options.containsKey(value));
        if (values.isEmpty && entry.value.options.containsKey(entry.value.defaultOption)) {
          values.add(entry.value.defaultOption);
        }
      }
      setState(() { _selectedFilters = selected; _filters = filters; });
      widget.onSelectFilter(selected, filters);
    } catch (_) {
      if (mounted && !_request.cancelled && widget.canUse()) {
        setState(() => _failed = true);
      }
    } finally {
      if (mounted && !_request.cancelled) {
        setState(() => _pending = false);
        widget.onPendingChanged(false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_request.cancelled || !widget.canUse()) {
      return Center(child: Text('search.source-blocked'.i18n));
    }
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_pending) const LinearProgressIndicator(),
          if (_failed) Text('search.unavailable'.i18n),
          for (final filter in _filters.entries) ...[
            Text(
              filter.value.title,
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final entry in filter.value.options.entries) ...[
                  PlatformToggleButton(
                    onChanged: (_) => _onSelectFilter(filter.key, entry.key),
                    checked: _selectedFilters[filter.key]?.contains(entry.key) ?? false,
                    text: entry.value,
                  ),
                ]
              ],
            ),
            const SizedBox(height: 16)
          ],
        ],
      ),
    );
  }
}
