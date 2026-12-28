import 'package:hive/hive.dart';
import 'package:jiruhub/services/achievements/catalog.dart';
import 'package:jiruhub/services/achievements/medal_book.dart';
import 'package:jiruhub/services/achievements/experience.dart';

/// Display data only. The caller supplies the visible collection for this card.
/// Only the owner's book contributes level rewards, never an editable look.
enum ShowcaseKind {
  achievement,
  medal,
  banner,
  frame,
  decoration,
  title;

  bool get canPin => this == achievement || this == medal;
}

enum ShowcaseRarity { common, rare, epic, legendary, special }

/// Unlocks are derived from the active book on every rebuild. The persisted
/// look may only select pieces available at that level.
enum LevelReward {
  jade(
    2,
    ShowcaseKind.frame,
    ShowcaseRarity.common,
    'Halo de jade',
    'Jade halo',
  ),
  narrator(
    4,
    ShowcaseKind.title,
    ShowcaseRarity.rare,
    'Cronista',
    'Chronicler',
    'star',
  ),
  stardust(
    7,
    ShowcaseKind.decoration,
    ShowcaseRarity.epic,
    'Polvo estelar',
    'Stardust',
  ),
  moon(
    10,
    ShowcaseKind.banner,
    ShowcaseRarity.epic,
    'Luna violeta',
    'Violet moon',
    'moon',
  ),
  sun(
    15,
    ShowcaseKind.frame,
    ShowcaseRarity.legendary,
    'Corona solar',
    'Solar crown',
  ),
  legend(
    20,
    ShowcaseKind.title,
    ShowcaseRarity.legendary,
    'Leyenda de Eri',
    'Eri legend',
    'fire',
  ),
  rose(
    30,
    ShowcaseKind.banner,
    ShowcaseRarity.special,
    'Cerezo en flor',
    'Cherry blossom',
    'flower',
  ),
  nova(
    50,
    ShowcaseKind.decoration,
    ShowcaseRarity.legendary,
    'Constelación áurea',
    'Golden constellation',
  );

  const LevelReward(
    this.level,
    this.kind,
    this.rarity,
    this.es,
    this.en, [
    this.glyph,
  ]);
  final int level;
  final ShowcaseKind kind;
  final ShowcaseRarity rarity;
  final String es, en;
  final String? glyph;
  String get id => 'eri-level-$name';
  String label(bool spanish) => spanish ? es : en;
  ShowcaseItem item(bool spanish) => ShowcaseItem._(
    id: id,
    name: label(spanish),
    kind: kind,
    rarity: rarity,
    glyph: glyph,
    description: spanish
        ? 'Recompensa del nivel $level.'
        : 'Level $level reward.',
  );
}

enum ProfileAccent { automatic, peach, rose, violet, ocean, mint }

enum ProfileMetric { anime, hours, rooms, streak }

typedef ProfileLevel = ({int number, int? xp, int? nextXp});
typedef _Map = Map<Object?, Object?>;

int? _count(Object? value) =>
    value is int && value >= 0 && value <= 2147483647 ? value : null;

String? _text(Object? value, int limit) {
  if (value is! String || value.length > limit || value.trim().isEmpty) {
    return null;
  }
  return value.trim();
}

class ShowcaseItem {
  const ShowcaseItem._({
    required this.id,
    required this.kind,
    required this.name,
    required this.rarity,
    this.description,
    this.icon,
    this.glyph,
    this.prize,
  });

  final String id, name;
  final ShowcaseKind kind;
  final ShowcaseRarity rarity;
  final String? description, icon, glyph;
  final Prize? prize;

  static const assetDirectory = 'assets/community/showcase/';

  // One packaged file, never a path, a URL or code points from a remote font.
  static final _file = RegExp(r'^[a-zA-Z0-9_-]{1,80}\.(png|webp)$');
  static final _identifier = RegExp(r'^[a-zA-Z0-9_-]{1,80}$');
  static ShowcaseItem? _read(Object? data) {
    if (data is! _Map) return null;
    final id = data['id'];
    final name = _text(data['name'], 100);
    final kind = ShowcaseKind.values
        .where((k) => k.name == data['kind'])
        .firstOrNull;
    if (id is! String ||
        !_identifier.hasMatch(id) ||
        id.startsWith('eri-level-') ||
        name == null ||
        kind == null) {
      return null;
    }
    final icon = data['icon'];
    return ShowcaseItem._(
      id: id,
      kind: kind,
      name: name,
      description: _text(data['description'], 500),
      icon: icon is String && _file.hasMatch(icon) ? icon : null,
      glyph: _text(data['glyph'], 20),
      rarity:
          ShowcaseRarity.values
              .where((r) => r.name == data['rarity'])
              .firstOrNull ??
          ShowcaseRarity.common,
    );
  }
}

/// Only this structure can be saved by the profile picker. It contains no
/// earned items, totals, user photo, bio, private library data or credentials.
class ProfileLook {
  const ProfileLook._(this.accent, this.pins, this.worn);

  static const maxPins = 5;
  final ProfileAccent accent;
  final List<String> pins;
  final Map<ShowcaseKind, String> worn;

  Map<String, Object> toJson() => {
    'accent': accent.name,
    'pins': pins,
    for (final entry in worn.entries) entry.key.name: entry.value,
  };

  bool includes(ShowcaseItem item) =>
      item.kind.canPin ? pins.contains(item.id) : worn[item.kind] == item.id;

  ProfileLook withAccent(ProfileAccent value) =>
      ProfileLook._(value, pins, worn);

  ProfileLook toggle(ShowcaseItem item) {
    if (item.kind.canPin) {
      final next = [...pins];
      if (!next.remove(item.id)) {
        if (next.length >= maxPins) return this;
        next.add(item.id);
      }
      return ProfileLook._(accent, List.unmodifiable(next), worn);
    }
    final next = {...worn};
    if (includes(item)) {
      next.remove(item.kind);
    } else {
      next[item.kind] = item.id;
    }
    return ProfileLook._(accent, pins, Map.unmodifiable(next));
  }

  ProfileLook move(int from, int to) {
    if (from < 0 ||
        to < 0 ||
        from >= pins.length ||
        to >= pins.length ||
        to == from) {
      return this;
    }
    final next = [...pins];
    next.insert(to, next.removeAt(from));
    return ProfileLook._(accent, List.unmodifiable(next), worn);
  }
}

class ProfileShowcase {
  ProfileShowcase._(
    this.level,
    this.stats,
    this.items,
    this._look, {
    this.experience,
    this.verifiedXp = false,
  });
  final Experience? experience;
  final bool verifiedXp;
  final ProfileLevel? level;
  final Map<ProfileMetric, int> stats;
  final Map<String, ShowcaseItem> items;
  final _Map _look;
  late final ProfileLook look = resolve(_look);

  factory ProfileShowcase.parse(Object? raw) {
    final data = raw is _Map ? raw : const <Object?, Object?>{};
    ProfileLevel? level;
    if (data['level'] case final _Map row) {
      final number = _count(row['number']);
      final total = _count(row['nextXp']);
      final current = _count(row['xp']);
      if (number != null) {
        level = (
          number: number,
          xp: current,
          nextXp: total == 0 ? null : total,
        );
      }
    }
    final stats = <ProfileMetric, int>{};
    if (data['stats'] case final _Map values) {
      for (final key in ProfileMetric.values) {
        if (_count(values[key.name]) case final n?) stats[key] = n;
      }
    }
    final items = <String, ShowcaseItem>{};
    if (data['items'] case final List<Object?> rows) {
      for (final row in rows) {
        final item = ShowcaseItem._read(row);
        if (item != null) items.putIfAbsent(item.id, () => item);
      }
    }
    final look = data['look'];
    return ProfileShowcase._(
      level,
      Map.unmodifiable(stats),
      Map.unmodifiable(items),
      look is _Map ? Map.unmodifiable(look) : const {},
    );
  }

  /// Only the owner may supply a local book. A remote item cannot grant a
  /// prize, influence progress, or masquerade as an earned local piece.
  ProfileShowcase withMedals(MedalBook? book, bool es) {
    if (book == null || book.earnedCount == 0) return this;
    final collection = withPrizes(Prize.values.where(book.owns), book.pins, es);
    final xp = book.experience;
    if (xp == null) return collection;
    return ProfileShowcase._(
      (number: xp.number, xp: xp.xp, nextXp: xp.nextXp),
      Map.unmodifiable({...stats, ProfileMetric.anime: xp.anime}),
      Map.unmodifiable({
        ...collection.items,
        for (final reward in LevelReward.values)
          if (reward.level <= xp.number) reward.id: reward.item(es),
      }),
      collection._look,
      experience: xp,
      verifiedXp: book.verified,
    );
  }

  ProfileShowcase withPrizes(
    Iterable<Prize> earned,
    List<Prize> pins,
    bool es,
  ) {
    String key(Prize p) => 'eri-prize-${p.name}';
    final visible = {
      ...items,
      for (final p in earned)
        key(p): ShowcaseItem._(
          id: key(p),
          name: p.label(es),
          description: p.hint(es),
          kind: p.kind == PrizeKind.medal
              ? ShowcaseKind.medal
              : ShowcaseKind.achievement,
          rarity: ShowcaseRarity.values.byName(p.rarity.name),
          prize: p,
        ),
    };
    final existing = _look['pins'];
    final hasPins =
        existing is List &&
        existing.any((id) => id is String && visible[id]?.kind.canPin == true);
    return ProfileShowcase._(
      level,
      stats,
      Map.unmodifiable(visible),
      {..._look, if (!hasPins) 'pins': pins.map(key).toList()},
      experience: experience,
      verifiedXp: verifiedXp,
    );
  }

  /// Reconcile old local preferences, an in-flight draft or a server response
  /// with the current inventory. Removed and mismatched items cannot reappear.
  ProfileLook resolve(Object? raw) {
    final data = raw is _Map ? raw : _look;
    final accent = ProfileAccent.values
        .where((v) => v.name == data['accent'])
        .firstOrNull;
    final pins = <String>{};
    if (data['pins'] case final List<Object?> ids) {
      for (final id in ids) {
        if (id is String && items[id]?.kind.canPin == true) pins.add(id);
        if (pins.length == ProfileLook.maxPins) break;
      }
    }
    final worn = <ShowcaseKind, String>{};
    for (final kind in ShowcaseKind.values.where((v) => !v.canPin)) {
      final id = data[kind.name];
      if (id is String && items[id]?.kind == kind) worn[kind] = id;
    }
    return ProfileLook._(
      accent ?? ProfileAccent.automatic,
      List.unmodifiable(pins),
      Map.unmodifiable(worn),
    );
  }
}

/// Provide only [save] once the server returns the current showcase.look.
/// [readLocal] marks a device-only selection. Both are owner-only callbacks.
class ShowcaseStore {
  const ShowcaseStore({required this.save, this.readLocal});
  factory ShowcaseStore.onDevice(Box<dynamic> settings) {
    String key(String owner) => 'eri-showcase-v1-$owner';
    return ShowcaseStore(
      readLocal: (owner) => settings.get(key(owner)),
      save: (owner, look) => settings.put(key(owner), look),
    );
  }

  final Object? Function(String owner)? readLocal;
  final Future<void> Function(String owner, Map<String, Object> look) save;
}
