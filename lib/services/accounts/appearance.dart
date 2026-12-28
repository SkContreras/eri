import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/theme/sameeri_palette.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import '../profiles/vault.dart';

enum BackgroundPattern { prism, waves, orbits, plain }

/// The same bounded set of values is used on the web and in the native UI.
class Appearance {
  static final shared = Appearance();
  static const defaults = <String, dynamic>{
    'columns': 6,
    'palette': 'auto',
    'accent': null,
  };
  static const _key = 'eri-appearance-v1', _pending = 'eri-appearance-edits-v1';
  final values = Rx<Json>(Json.of(defaults));
  final edits = ValueNotifier(0);
  // Local to this device. Keep the synced web appearance schema unchanged.
  static const _patternKey = 'eri-background-pattern';
  final pattern = BackgroundPattern.prism.obs;

  Future<void> setPattern(BackgroundPattern next) async {
    pattern.value = next;
    await JiruHubStorage.settings.put(_patternKey, next.name);
  }

  Json _dirty = {};
  Json get pending => Json.of(_dirty);

  static Json valid(Object? source) {
    if (source is! Map) return {};
    final accent = source['accent'];
    return {
      if (const {4, 6, 8}.contains(source['columns']))
        'columns': source['columns'],
      if (const {
        'neutral',
        'neon',
        'amber',
        'auto',
      }.contains(source['palette']))
        'palette': source['palette'],
      if (source.containsKey('accent') &&
          (accent == null ||
              accent is String &&
                  RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(accent)))
        'accent': accent,
    };
  }

  void restore() {
    final box = JiruHubStorage.settings;
    final saved = box.get(_patternKey);
    pattern.value = BackgroundPattern.values.firstWhere(
      (item) => item.name == saved,
      orElse: () => BackgroundPattern.prism,
    );
    values.value = {...defaults, ...valid(box.get(_key))};
    _dirty = valid(box.get(_pending));
  }

  Future<void> update(Json patch) async {
    final next = valid(patch);
    _dirty.addAll(next);
    values.value = {...values.value, ...next};
    edits.value++;
    await _save();
  }

  Future<void> _save() =>
      JiruHubStorage.settings.putAll({_key: values.value, _pending: pending});

  Future<void> reconcile(
    Object? remote,
    Json sent, {
    required bool initial,
  }) async {
    final received = valid(remote);
    if (initial) {
      // A new profile adopts existing preferences. Keep unsent offline edits
      // when this is a returning owner, including after restarting the app.
      _dirty.removeWhere((k, v) => received.containsKey(k));
    }
    for (final entry in sent.entries) {
      if (_dirty[entry.key] == entry.value &&
          received[entry.key] == entry.value) {
        _dirty.remove(entry.key);
      }
    }
    final next = {...values.value, ...received, ..._dirty};
    if (initial ||
        sent.isNotEmpty ||
        next.keys.any((k) => next[k] != values.value[k])) {
      values.value = next;
      await _save();
    }
  }

  SameeriPalette? get palette {
    final data = values.value;
    final preset = data['palette'];
    final hex = data['accent'] as String?;
    if (preset == 'auto' && hex == null) return null;
    final (bg, panel, accent, alt) = switch (preset) {
      'amber' => (0xff19130f, 0xff33251c, 0xffffae67, 0xffffd49a),
      'neutral' => (0xff101113, 0xff202225, 0xffc6cee0, 0xffc2dbce),
      _ => (0xff100d20, 0xff211b39, 0xffb99aff, 0xff73e4d0),
    };
    final primary = SameeriPalette.readable(
      Color(
        hex == null
            ? accent
            : 0xff000000 | int.parse(hex.substring(1), radix: 16),
      ),
    );
    return SameeriPalette(
      background: Color(bg),
      surface: Color(panel),
      accent: primary,
      accentSoft: Color.lerp(primary, Colors.white, .26)!,
      accentAlt: Color(alt),
    );
  }
}

class CatalogDensity extends InheritedWidget {
  const CatalogDensity({
    super.key,
    required this.columns,
    required super.child,
  });
  final int columns;
  static int? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CatalogDensity>()?.columns;
  @override
  bool updateShouldNotify(CatalogDensity oldWidget) =>
      oldWidget.columns != columns;
}
