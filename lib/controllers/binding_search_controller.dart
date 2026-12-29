import 'dart:collection';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

typedef BindingPage<T> = ({List<T> items, bool hasMore});
typedef BindingPageLoader<T> =
    Future<BindingPage<T>> Function(
      String query,
      int page,
      CancelToken cancelToken,
    );

/// Owns one binding search generation, including its current HTTP request.
/// A transport that finishes after cancellation cannot publish into a new query.
class BindingSearchController<T> extends ChangeNotifier {
  BindingSearchController({
    required String initialQuery,
    required BindingPageLoader<T> loadPage,
    this.onEmpty,
    this.onError,
  }) : _query = initialQuery.trim(),
       _loadPage = loadPage;

  final BindingPageLoader<T> _loadPage;
  final VoidCallback? onEmpty;
  final ValueChanged<Object>? onError;
  final _items = <T>[];
  late final List<T> items = UnmodifiableListView(_items);
  String _query;
  int _nextPage = 1;
  bool _loading = true;
  bool _hasMore = true;
  bool _disposed = false;
  CancelToken? _request;
  Future<void>? _pending;

  String get query => _query;
  bool get isLoading => _loading;
  bool get hasMore => _hasMore;

  Future<void> refresh(String query) {
    if (_disposed) return Future<void>.value();
    query = query.trim();
    // A mobile refresh animation can ask for the search that submit just began.
    if (_request != null && _nextPage == 1 && _query == query) {
      return _pending ?? Future<void>.value();
    }
    _request?.cancel('Binding search replaced');
    _request = null;
    _pending = null;
    _query = query;
    _nextPage = 1;
    _hasMore = query.isNotEmpty;
    _items.clear();
    if (!_hasMore) {
      _loading = false;
      notifyListeners();
      return Future<void>.value();
    }
    return loadNext();
  }

  Future<void> loadNext() {
    if (_disposed || !_hasMore || _query.isEmpty) return Future<void>.value();
    if (_request != null) return _pending ?? Future<void>.value();
    final token = CancelToken();
    _request = token;
    _loading = true;
    notifyListeners();
    final pending = _load(token, _query, _nextPage);
    _pending = pending;
    return pending;
  }

  bool _ownsRequest(CancelToken token) =>
      !_disposed && identical(_request, token);

  bool _current(CancelToken token) => _ownsRequest(token) && !token.isCancelled;

  Future<void> _load(CancelToken token, String query, int page) async {
    try {
      final result = await _loadPage(query, page, token);
      if (!_current(token)) return;
      _items.addAll(result.items);
      _nextPage = page + 1;
      _hasMore = result.hasMore;
      if (result.items.isEmpty && !_hasMore) onEmpty?.call();
    } catch (error) {
      if (_current(token) &&
          !(error is DioException && CancelToken.isCancel(error))) {
        onError?.call(error);
      }
    } finally {
      if (_ownsRequest(token)) {
        _request = null;
        _pending = null;
        _loading = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _request?.cancel('Binding search closed');
    _request = null;
    _pending = null;
    super.dispose();
  }
}
