import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:path/path.dart' as p;

class LocalProfile {
  const LocalProfile(this.id, this.name, this.color, this.edited);
  final String id, name;
  final int color, edited;
  bool get original => id == 'local';
  String directory(String root) =>
      original ? root : p.join(root, 'profiles', id);
  static bool validName(String name) =>
      name.trim().isNotEmpty &&
      name.runes.length <= 32 &&
      !RegExp(r'[\x00-\x1f\x7f]').hasMatch(name);
  bool get valid =>
      (original || RegExp(r'^[0-9a-f]{32}$').hasMatch(id)) &&
      validName(name) &&
      color >= 0 &&
      color < 6 &&
      edited >= 0;
  Map<String, Object> json() => {
    'id': id,
    'name': name,
    'color': color,
    'edited': edited,
  };
}

/// One storage root per local profile. Select before Hive, Isar, cookies and
/// playback are initialized to avoid reusing a live handle from another user.
class ProfileBook {
  ProfileBook._(this._file, this._list, this.activeId);
  final File _file;
  List<LocalProfile> _list;
  List<LocalProfile> get profiles => List.unmodifiable(_list);
  final String activeId;
  LocalProfile get active => _list.firstWhere((p) => p.id == activeId);
  static Future<ProfileBook> open(
    String root, {
    Future<String> Function(List<LocalProfile>)? choose,
  }) async {
    final file = File(p.join(root, 'eri-profiles-v1.json'));
    var profiles = const [LocalProfile('local', 'Eri', 0, 0)];
    if (await file.exists()) {
      final data = jsonDecode(await file.readAsString()) as List<dynamic>;
      profiles = [
        for (final r in data.cast<Map<String, dynamic>>())
          LocalProfile(
            r['id'] as String,
            r['name'] as String,
            r['color'] as int,
            r['edited'] as int,
          ),
      ];
      if (profiles.isEmpty ||
          !profiles.first.original ||
          profiles.any((p) => !p.valid) ||
          profiles.map((p) => p.id).toSet().length != profiles.length) {
        throw const FormatException('Invalid profile index');
      }
    }
    final id = profiles.length > 1 && choose != null
        ? await choose(List.unmodifiable(profiles))
        : 'local';
    if (!profiles.any((p) => p.id == id)) {
      throw const FormatException('Unknown profile');
    }
    return ProfileBook._(file, profiles, id);
  }

  Future<void> _write(List<LocalProfile> next) async {
    if (next.any((p) => !p.valid)) {
      throw const FormatException('Invalid profile');
    }
    final pending = File('${_file.path}.pending');
    await pending.writeAsString(
      jsonEncode(next.map((p) => p.json()).toList()),
      flush: true,
    );
    await pending.rename(_file.path);
    _list = next;
  }

  Future<void> add(String name, int color) async {
    final random = Random.secure();
    final id = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    await _write([
      ..._list,
      LocalProfile(
        id,
        name.trim(),
        color,
        DateTime.now().millisecondsSinceEpoch,
      ),
    ]);
  }

  Future<void> edit(String name, int color, {int? time}) async {
    final updated = LocalProfile(
      activeId,
      name.trim(),
      color,
      time ?? DateTime.now().millisecondsSinceEpoch,
    );
    await _write([
      for (final item in _list)
        if (item.id == activeId) updated else item,
    ]);
  }
}
