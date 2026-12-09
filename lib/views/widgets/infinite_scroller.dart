import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:jiruhub/views/widgets/platform_widget.dart';
import 'package:easy_refresh/easy_refresh.dart';

class InfiniteScroller extends StatefulWidget {
  const InfiniteScroller({
    super.key,
    required this.child,
    required this.onRefresh,
    required this.onLoad,
    this.refreshOnStart = true,
    this.enableInfiniteScroll = true,
    this.easyRefreshController,
  });

  final Widget child;
  final Future<void> Function() onRefresh;
  final Future<void> Function() onLoad;
  final bool refreshOnStart;
  final bool enableInfiniteScroll;
  final EasyRefreshController? easyRefreshController;

  @override
  State<InfiniteScroller> createState() => _InfiniteScrollerState();
}

class _InfiniteScrollerState extends State<InfiniteScroller> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (!Platform.isAndroid && widget.refreshOnStart) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_refresh());
      });
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (!mounted || _busy) return;
    _busy = true;
    try {
      await action();
    } catch (error, stack) {
      // Release the lock even if a consumer's refresh/load fails.
      debugPrint('InfiniteScroller: ${error.runtimeType}\n$stack');
    } finally {
      _busy = false;
    }
  }

  Future<void> _refresh() => _run(widget.onRefresh);

  Future<void> _load() async {
    if (!widget.enableInfiniteScroll) return;
    await _run(widget.onLoad);
  }

  void _onScroll(ScrollMetrics metrics) {
    if (metrics.maxScrollExtent > 0 &&
        metrics.pixels >= metrics.maxScrollExtent - 120) {
      unawaited(_load());
    }
  }

  Widget _buildAndroid(BuildContext context) {
    return EasyRefresh(
      controller: widget.easyRefreshController,
      onRefresh: _refresh,
      header: const ClassicHeader(
        processedDuration: Duration.zero,
        showMessage: false,
        showText: false,
      ),
      footer: const ClassicFooter(
        processedDuration: Duration.zero,
        showMessage: false,
        showText: false,
      ),
      refreshOnStart: widget.refreshOnStart,
      onLoad: widget.enableInfiniteScroll ? _load : null,
      child: widget.child,
    );
  }

  Widget _buildDesktop(BuildContext context) {
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification is ScrollUpdateNotification && notification.depth == 0) {
          _onScroll(notification.metrics);
        }
        return false;
      },
      child: widget.child,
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
