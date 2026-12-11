import 'package:flutter/material.dart';

/// Lazy-entry signal for the Android detail TabBarView. Flutter may build this
/// child while an adjacent tab is visible, so building alone never loads music.
class DetailMusicTab extends StatefulWidget {
  const DetailMusicTab({
    super.key,
    required this.index,
    required this.onSelected,
    required this.builder,
    this.onDeferred,
  }) : assert(index >= 0);

  final int index;
  final VoidCallback onSelected;
  final Widget Function(BuildContext context, VoidCallback onDefer) builder;
  final VoidCallback? onDeferred;

  @override
  State<DetailMusicTab> createState() => _DetailMusicTabState();
}

class _DetailMusicTabState extends State<DetailMusicTab> {
  TabController? _controller;
  bool _selected = false;
  bool _notified = false;
  int _selectionEpoch = 0;
  int? _scheduledEpoch;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = DefaultTabController.maybeOf(context);
    if (!identical(controller, _controller)) {
      _controller?.removeListener(_selectionChanged);
      _controller = controller;
      ++_selectionEpoch;
      _scheduledEpoch = null;
      controller?.addListener(_selectionChanged);
    }
    _selectionChanged();
  }

  @override
  void didUpdateWidget(covariant DetailMusicTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index) _selectionChanged();
  }

  void _selectionChanged() {
    final controller = _controller;
    final selected =
        controller != null &&
        widget.index < controller.length &&
        controller.index == widget.index;
    if (_selected != selected) {
      _selected = selected;
      _notified = false;
      ++_selectionEpoch;
      _scheduledEpoch = null;
    }
    if (!selected || _notified || _scheduledEpoch == _selectionEpoch) return;
    final epoch = _selectionEpoch;
    _scheduledEpoch = epoch;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          epoch != _selectionEpoch ||
          !_selected ||
          !identical(controller, _controller) ||
          controller.index != widget.index) {
        return;
      }
      _scheduledEpoch = null;
      _notified = true;
      widget.onSelected();
    });
    // Direct index changes do not necessarily run an animation or request a
    // frame. Make the lazy-entry callback observable in that case as well.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _defer() {
    if (!mounted) return;
    final controller = _controller;
    if (controller != null && controller.length > 0) controller.animateTo(0);
    widget.onDeferred?.call();
  }

  @override
  void dispose() {
    ++_selectionEpoch;
    _controller?.removeListener(_selectionChanged);
    _controller = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _defer);
}
