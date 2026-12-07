import 'package:jiruhub/models/featured.dart';

/// Process-local only; never persists a selected title across app restarts.
class FeaturedSession {
  static final shared = FeaturedSession();
  String? _key;
  List<Featured>? _items;
  DateTime? _created;
  String? _selected;

  List<Featured>? restore(String key, DateTime now) {
    if (_key != key || _created == null ||
        now.difference(_created!) >= const Duration(minutes: 30)) return null;
    return _items;
  }

  void remember(String key, List<Featured> items, DateTime now) {
    if (items.isEmpty) return;
    if (_key != key) _selected = null;
    _key = key;
    _items = List<Featured>.unmodifiable(items);
    _created = now;
    if (!_items!.any((item) => item.identity == _selected)) {
      _selected = _items!.first.identity;
    }
  }

  int indexFor(String key, List<Featured> items) {
    if (_key != key) return 0;
    final index = items.indexWhere((item) => item.identity == _selected);
    return index < 0 ? 0 : index;
  }

  void select(String key, Featured item) {
    if (_key == key && (_items?.any((i) => i.identity == item.identity) ?? false)) {
      _selected = item.identity;
    }
  }

  void clear() {
    _key = null;
    _items = null;
    _created = null;
    _selected = null;
  }
}
