import 'dart:async';
import 'package:flutter/foundation.dart';

class FeaturedCarouselController extends ChangeNotifier {
  FeaturedCarouselController(this.count) { _schedule(); }
  final int count;
  int _index = 0;
  int get index => _index;
  int generation = 0;
  bool _hover = false, _active = true;
  Timer? _timer;

  void _schedule() {
    _timer?.cancel();
    if (_active && !_hover && count > 1) {
      _timer = Timer(const Duration(seconds: 12), next);
    }
  }

  void select(int index) {
    if (count == 0) return;
    _index = (index % count + count) % count;
    generation++;
    _schedule();
    notifyListeners();
  }
  void next() => select(_index + 1);
  void previous() => select(_index - 1);
  void hover(bool value) { _hover = value; _schedule(); }
  void setActive(bool value) {
    if (_active == value) return;
    _active = value;
    _schedule();
    notifyListeners();
  }
  bool get active => _active;
  @override
  void dispose() { _timer?.cancel(); super.dispose(); }
}
