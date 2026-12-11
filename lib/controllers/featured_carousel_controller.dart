import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:jiruhub/models/featured.dart';

class FeaturedCarouselController extends ChangeNotifier {
  FeaturedCarouselController(int count, {bool rotation = true,
      Duration interval = const Duration(seconds: 12), int initialIndex = 0,
      List<Featured> items = const []})
      : _count = count, _items = List.unmodifiable(items), _rotation = rotation, _interval = interval,
        _index = count > 0 ? initialIndex.clamp(0, count - 1).toInt() : 0 {
    _schedule();
  }

  FeaturedCarouselController.forItems(List<Featured> items, {bool rotation = true,
      Duration interval = const Duration(seconds: 12), int initialIndex = 0})
      : this(items.length, items: items, rotation: rotation,
          interval: interval, initialIndex: initialIndex);

  List<Featured> _items;
  List<Featured> get items => _items;
  int _count;
  int get count => _count;
  Featured? get current => _index < items.length ? items[_index] : null;
  int _index;
  int get index => _index;
  int generation = 0;
  bool _rotation, _hover = false, _active = true, _mediaBusy = false, _scrollPaused = false;
  bool get scrollPaused => _scrollPaused;
  void setScrollPaused(bool value) {
    if (_scrollPaused == value) return;
    _scrollPaused = value;
    _schedule();
  }
  Duration _interval;
  Timer? _timer;
  VoidCallback? beforeSelectionChange;
  ValueChanged<Featured>? onManualSkip;
  Duration? _mediaWatchdog = const Duration(seconds: 45);
  Duration? get mediaWatchdog => _mediaWatchdog;
  set mediaWatchdog(Duration? value) {
    if (_mediaWatchdog == value) return;
    _mediaWatchdog = value;
    if (_mediaBusy) _schedule();
  }

  bool get active => _active;
  bool get mediaBusy => _mediaBusy;

  void configure({required bool rotation, required Duration interval}) {
    if (_rotation == rotation && _interval == interval) return;
    _rotation = rotation;
    _interval = interval;
    _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    if (!_active || !_rotation || _hover || _scrollPaused || count <= 1) return;
    final captured = generation;
    final interval = _mediaBusy ? _mediaWatchdog : _interval;
    if (interval == null) return;
    _timer = Timer(interval, () {
      if (captured == generation && _active && _rotation && !_hover && !_scrollPaused) select(_index + 1, manual: false);
    });
  }

  void updateItems(List<Featured> next) {
    final previous = current?.identity;
    final wasSingle = count <= 1;
    _items = List.unmodifiable(next);
    _count = next.length;
    final position = next.indexWhere((item) => item.identity == previous);
    _index = position < 0 ? 0 : position;
    if (current?.identity != previous) {
      beforeSelectionChange?.call();
      generation++;
      _mediaBusy = false;
      _schedule();
    } else if (wasSingle != (count <= 1)) {
      _schedule();
    }
  }

  void select(int index, {bool manual = true}) {
    if (count <= 1) return;
    final target = (index % count + count) % count;
    if (target == _index) { _schedule(); return; }
    final previous = current;
    if (manual && previous != null) onManualSkip?.call(previous);
    beforeSelectionChange?.call();
    _index = target;
    generation++;
    _mediaBusy = false;
    _schedule();
    notifyListeners();
  }
  void next() => select(_index + 1);
  void previous() => select(_index - 1);

  void setMediaBusy(int selection, bool busy) {
    if (selection != generation || !_active || busy == _mediaBusy) return;
    _mediaBusy = busy;
    _schedule();
  }

  void hover(bool value) {
    if (_hover == value) return;
    _hover = value;
    _schedule();
  }
  void setActive(bool value,{bool suspendPreview=true}) {
    if (_active == value) {
      if(!value&&suspendPreview)beforeSelectionChange?.call();
      return;
    }
    if (!value&&suspendPreview) beforeSelectionChange?.call();
    _active = value;
    _mediaBusy = false;
    _schedule();
    notifyListeners();
  }
  @override
  void dispose() { _timer?.cancel(); super.dispose(); }
}
