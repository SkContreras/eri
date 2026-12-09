import 'dart:async';
import 'dart:io';

import 'package:easy_refresh/easy_refresh.dart';
import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_i18n/flutter_i18n.dart';
import 'package:get/get.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/views/widgets/button.dart';
import 'package:jiruhub/views/widgets/extension_item_card.dart';
import 'package:jiruhub/views/widgets/infinite_scroller.dart';
import 'package:jiruhub/views/widgets/messenger.dart';
import 'package:jiruhub/views/widgets/platform_widget.dart';
import 'package:jiruhub/views/widgets/search_appbar.dart';

class ExtensionSearcherPage extends fluent.StatefulWidget {
  const ExtensionSearcherPage({
    super.key,
    required this.package,
    this.keyWord,
  });
  final String package;
  final String? keyWord;

  @override
  fluent.State<ExtensionSearcherPage> createState() =>
      _ExtensionSearcherPageState();
}

class _ExtensionSearcherPageState extends fluent.State<ExtensionSearcherPage> {
  late ExtensionService _runtime;
  StreamSubscription<dynamic>? _accessSubscription;
  int _accessGeneration = 0;
  int _queryGeneration = 0;
  DiscoverCancellation _queryRequest = DiscoverCancellation();
  DiscoverCancellation _filterRequest = DiscoverCancellation();
  bool _pagePending = false;
  bool _pageFailed = false;

  void _invalidateQuery() {
    ++_queryGeneration;
    _queryRequest.cancel();
    _queryRequest = DiscoverCancellation();
    _pagePending = false;
  }
  late bool _lastAccessAllowed;
  bool get _allowed => SearchSourceAccess.canOpen(widget.package);
  bool _currentAccess(int generation) => mounted && generation == _accessGeneration && _allowed;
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
    _lastAccessAllowed = _allowed;
    _accessSubscription = JiruHubStorage.settings.watch(key: SettingKey.enableNSFW)
        .listen((_) {
      if (!mounted || _lastAccessAllowed == _allowed) return;
      _lastAccessAllowed = _allowed;
      ++_accessGeneration;
      _invalidateQuery();
      _filterRequest.cancel();
      _filterRequest = DiscoverCancellation();
      setState(() {
        _data.clear();
        _pageFailed = false;
        _page = 1;
        _filters = null;
        _selectedFilters = {};
        _isLoading = _lastAccessAllowed;
      });
      if (_lastAccessAllowed) {
        SchedulerBinding.instance.addPostFrameCallback((_) {
          if (mounted && _allowed) _initFilters();
        });
      }
    });
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted && _allowed) _initFilters();
    });
  }

  @override
  void dispose() {
    ++_accessGeneration;
    _queryRequest.cancel();
    _filterRequest.cancel();
    _accessSubscription?.cancel();
    _textEditingController.dispose();
    super.dispose();
  }

  Future<void> _initFilters() async {
    if (!mounted || !_allowed) return;
    final generation = _accessGeneration;
    try {
      final filters = await DiscoverRequestScheduler.shared.schedule(
        _runtime, _filterRequest, () => _runtime.createFilter());
      if (!_currentAccess(generation)) return;
      setState(() {
        _filters = filters.isEmpty ? null : filters;
        _selectedFilters = {
          for (final entry in filters.entries) entry.key: [entry.value.defaultOption],
        };
      });
    } catch (_) {
      // Extensions without native filters remain browsable.
      if (!_currentAccess(generation)) return;
      setState(() {
        _filters = null;
        _selectedFilters = {};
      });
    }
  }

  Future<void> _onRefresh() async {
    if (!mounted || !_allowed) return;
    _invalidateQuery();
    setState(() {
      _page = 1;
      _pageFailed = false;
      _data.clear();
    });
    await _onLoad();
  }

  Future<void> _onLoad() async {
    if (!mounted || !_allowed || _pagePending) return;
    final access = _accessGeneration;
    final queryGeneration = _queryGeneration;
    final request = _queryRequest;
    final runtime = _runtime;
    final keyword = _keyWord.trim();
    final page = _page;
    final filters = {
      for (final entry in _selectedFilters.entries) entry.key: List<String>.of(entry.value),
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
      if (data.isEmpty) {
        showPlatformSnackbar(
          context: context,
          content: "common.no-more-data".i18n,
          severity: fluent.InfoBarSeverity.warning,
        );
      }
      _data.addAll(data);
      _page++;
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
    if (!_allowed || !mounted) return;
    final normalized = keyWord.trim();
    if (normalized == _keyWord && !_pageFailed) return;
    _keyWord = normalized;
    unawaited(_onRefresh());
  }

  _onFilter(BuildContext context) {
    if (!_allowed || _filters == null) return;
    final fiterWidget = _ExtensionFilterWidget(
      runtime: _runtime,
      accessRequest: _filterRequest,
      canUse: () => mounted && _allowed,
      filters: _filters!,
      selectedFilters: _selectedFilters,
      onSelectFilter: (selectedFilters, filters) {
        if (!mounted || !_allowed) return;
        _selectedFilters = selectedFilters;
        _filters = filters;
      },
    );

    if (Platform.isAndroid) {
      showModalBottomSheet(
        context: context,
        builder: (context) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(
                left: 16,
                right: 16,
                top: 16,
              ),
              child: Row(
                children: [
                  TextButton(
                    onPressed: () {
                      Get.back();
                    },
                    child: Text("common.cancel".i18n),
                  ),
                  const Spacer(),
                  FilledButton(
                    onPressed: () {
                      Get.back();
                      _easyRefreshController.callRefresh();
                    },
                    child: Text("common.confirm".i18n),
                  )
                ],
              ),
            ),
            const Divider(),
            Expanded(
                child: Padding(
              padding: const EdgeInsets.only(
                left: 16,
                right: 16,
                top: 16,
              ),
              child: fiterWidget,
            ))
          ],
        ),
      );
      return;
    }

    fluent.showDialog(
      context: context,
      builder: (context) {
        return fluent.ContentDialog(
          title: Text('search.filter'.i18n),
          content: fiterWidget,
          actions: [
            fluent.Button(
              child: Text('common.cancel'.i18n),
              onPressed: () {
                router.pop();
              },
            ),
            fluent.FilledButton(
              child: Text('common.confirm'.i18n),
              onPressed: () {
                router.pop();
                _onRefresh();
              },
            ),
          ],
        );
      },
    );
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
        if (_pageFailed) TextButton(onPressed: _pagePending ? null : _onLoad,
          child: Text('search.retry'.i18n)),
        Expanded(child: InfiniteScroller(
        onRefresh: _onRefresh,
        onLoad: _onLoad,
        easyRefreshController: _easyRefreshController,
        child: LayoutBuilder(
          builder: (context, constraints) => GridView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: constraints.maxWidth ~/ 120,
              childAspectRatio: 0.7,
              crossAxisSpacing: 16,
              mainAxisSpacing: 16,
            ),
            itemCount: _data.length,
            itemBuilder: (context, index) {
              final item = _data[index];
              return ExtensionItemCard(
                title: item.title,
                url: item.url,
                package: widget.package,
                canOpen: () => _allowed,
                cover: item.cover,
                update: item.update,
                headers: item.headers,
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
              if (_filters != null)
                fluent.IconButton(
                  icon: const Icon(fluent.FluentIcons.filter),
                  onPressed: () => _onFilter(context),
                ),
              const SizedBox(width: 8),
              SizedBox(
                width: 300,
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
                ),
              )
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (_pageFailed) fluent.Button(onPressed: _pagePending ? null : _onLoad,
          child: Text('search.retry'.i18n)),
        Expanded(
          child: InfiniteScroller(
            onRefresh: _onRefresh,
            onLoad: _onLoad,
            child: LayoutBuilder(
              builder: ((context, constraints) => GridView.builder(
                    padding: const EdgeInsets.all(16),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: constraints.maxWidth ~/ 160,
                      childAspectRatio: 0.6,
                      crossAxisSpacing: 16,
                      mainAxisSpacing: 16,
                    ),
                    itemCount: _data.length,
                    itemBuilder: (context, index) {
                      final item = _data[index];
                      return ExtensionItemCard(
                        title: item.title,
                        url: item.url,
                        package: widget.package,
                        canOpen: () => _allowed,
                        cover: item.cover,
                        update: item.update,
                        headers: item.headers,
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
    final extensionMissing = Text(
      FlutterI18n.translate(
        context,
        'common-extension-missing',
        translationParams: {'package': widget.package},
      ),
    );
    if (runtime == null) {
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
    _runtime = runtime;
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
    required this.filters,
  });
  final ExtensionService runtime;
  final DiscoverCancellation accessRequest;
  final bool Function() canUse;
  final Map<String, ExtensionFilter> filters;
  final Map<String, List<String>> selectedFilters;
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
      if (mounted) setState(() {});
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
      if (mounted && !_request.cancelled) setState(() => _pending = false);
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
