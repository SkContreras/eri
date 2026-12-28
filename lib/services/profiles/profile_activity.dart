import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:jiruhub/models/anime_theme.dart';
import 'package:jiruhub/services/community/links.dart';

typedef ActivityJson = Map<String, dynamic>;

enum ActivityKind { anime, music }

/// A display caption and, when available, a public catalog reference.
/// This object cannot carry a player URI, file path or episode locator.
class ActivityItem {
  const ActivityItem._(
    this.kind,
    this.title,
    this.id, {
    this.episode,
    this.season,
    this.artist,
  });
  final ActivityKind kind;
  final String title;
  final int? id, season;
  final String? episode, artist;

  static final _private = RegExp(
    r'://|www\.|\\|^/|[?&]\w+=|^(?:file|data|magnet|content):|[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]',
    caseSensitive: false,
  );
  static final _number = RegExp(r'^\d{1,5}(\.\d{1,3})?$');

  static String? _text(Object? raw, int max) {
    if (raw is! String || raw.length > 1024) return null;
    final s = raw.trim();
    if (s.isEmpty || _private.hasMatch(s)) return null;
    return String.fromCharCodes(s.runes.take(max)).trim();
  }

  static ActivityItem? anime(
    String name, {
    String? episode,
    int? season,
    int? id,
  }) {
    final safe = _text(name, 120);
    if (safe == null) return null;
    return ActivityItem._(
      ActivityKind.anime,
      safe,
      id != null && id > 0 && id <= 99999999 ? id : null,
      episode: episode != null && _number.hasMatch(episode) ? episode : null,
      season: season != null && season > 0 && season <= 999 ? season : null,
    );
  }

  static ActivityItem? song(AnimeTheme track) {
    if (track.spoiler || track.nsfw) return null;
    return _music(
      track.title,
      track.artists.take(5).join(', '),
      EriLink.parseMusicId(track.id),
    );
  }

  static ActivityItem? _music(Object? name, Object? artist, int? id) {
    final safe = _text(name, 120);
    if (safe == null) return null;
    return ActivityItem._(
      ActivityKind.music,
      safe,
      id != null && id > 0 && id <= 2147483647 ? id : null,
      artist: _text(artist, 90),
    );
  }

  static ActivityItem? parse(Object? raw) {
    if (raw is! Map || raw['title'] is! String) return null;
    final id = raw['id'] is int ? raw['id'] as int : null;
    return switch (raw['kind']) {
      'music' => _music(raw['title'], raw['artist'], id),
      'anime' => anime(
        raw['title'] as String,
        id: id,
        episode: raw['episode'] is String ? raw['episode'] as String : null,
        season: raw['season'] is int ? raw['season'] as int : null,
      ),
      _ => null,
    };
  }

  ActivityJson toJson() => {
    'kind': kind.name,
    'title': title,
    if (id != null) 'id': id,
    if (season != null) 'season': season,
    if (episode != null) 'episode': episode,
    if (artist != null) 'artist': artist,
  };

  EriLink? get link => kind == ActivityKind.music
      ? EriLink.music('$id', title)
      : EriLink.title(id, title);
}

/// The latest actual player owns the caption. Disposing an earlier player
/// (or an idle controller in another tab) cannot stop the new one.
class PlaybackFeed extends ValueNotifier<ActivityItem?> {
  PlaybackFeed() : super(null);
  static final shared = PlaybackFeed();
  Object? _source;

  void report(Object source, ActivityItem? item) {
    if (item == null && !identical(_source, source)) return;
    _source = item == null ? null : source;
    value = item;
  }
}

/// One opt-in per kind, social card and device. Nothing is sent before
/// consent. Stop and replacement commands are serialized without awaiting
/// the network in any media event handler.
class ProfileActivity extends ChangeNotifier {
  ProfileActivity({
    required this.feed,
    required this.request,
    required this.readSettings,
    required this.saveSettings,
  });
  final PlaybackFeed feed;
  final Future<ActivityJson> Function(String action, ActivityJson args) request;
  final Object? Function(String owner) readSettings;
  final Future<void> Function(String owner, ActivityJson flags) saveSettings;

  String? _owner;
  bool _visible = false;
  final _allowed = <ActivityKind>{};
  bool allowed(ActivityKind kind) => _allowed.contains(kind);
  bool get visible => _visible;
  bool get bound => _owner != null;
  int _version = 0;
  bool saving = false;
  bool shared = false;
  bool unavailable = false;
  ActivityItem? _previous;
  ActivityItem? get current =>
      _owner == null || identical(feed.value, _previous) ? null : feed.value;
  ActivityItem? _wanted;
  String? _session;
  Timer? _pulse;
  Future<void> _tail = Future.value();
  Future<void> get idle => _tail;

  void bind(String? owner, {required bool visible}) {
    if (owner == _owner && visible == _visible) return;
    if (owner != _owner) {
      if (_owner != null) {
        feed.removeListener(_changed);
        _previous = feed.value;
      }
      ++_version;
      _pulse?.cancel();
      _session = null;
      _wanted = null;
      shared = unavailable = saving = false;
      _allowed.clear();
      _owner = owner;
      if (owner != null) {
        try {
          final saved = readSettings(owner);
          if (saved is Map) {
            for (final kind in ActivityKind.values) {
              if (saved[kind.name] == true) _allowed.add(kind);
            }
          }
        } catch (_) {
          // A missing local preference is never consent.
        }
        feed.addListener(_changed);
      }
    }
    _visible = owner != null && visible;
    _changed();
  }

  Future<bool> setAllowed(ActivityKind kind, bool enable) async {
    final owner = _owner;
    if (owner == null || saving || (enable && !_visible)) return false;
    final next = {..._allowed};
    if (enable) {
      next.add(kind);
    } else {
      next.remove(kind);
      // Withdrawing consent takes effect even if local storage is full.
      _allowed.remove(kind);
    }
    saving = true;
    _changed();
    try {
      await saveSettings(owner, {
        for (final k in ActivityKind.values) k.name: next.contains(k),
      });
      if (_owner != owner) return false;
      _allowed
        ..clear()
        ..addAll(next);
      return true;
    } catch (_) {
      return false;
    } finally {
      if (_owner == owner) {
        saving = false;
        _changed();
      }
    }
  }

  void _changed() {
    final item = current;
    final wanted = item != null && _visible && allowed(item.kind) ? item : null;
    if (!identical(wanted, _wanted)) {
      _pulse?.cancel();
      ++_version;
      _wanted = wanted;
      shared = unavailable = false;
      _queue();
    }
    notifyListeners();
  }

  void _queue() {
    final owner = _owner;
    if (owner == null) return;
    final item = _wanted;
    final version = _version;
    _tail = _tail.then((_) async {
      if (_owner != owner || version != _version) return;
      if (item == null) {
        final key = _session;
        _session = null;
        if (key != null) await _withdraw(key);
        return;
      }
      final keep = shared && _session != null;
      final random = Random.secure();
      final key = _session = keep
          ? _session!
          : base64Url.encode(List.generate(24, (_) => random.nextInt(256)));
      bool valid() => owner == _owner && key == _session && version == _version;
      try {
        final reply = await request(keep ? 'activity_keep' : 'activity_start', {
          'session': key,
          if (!keep) 'item': item.toJson(),
        });
        if (!valid()) return;
        shared = reply['active'] == true;
        unavailable = !shared;
        // An older device must not take the title back from a newer one.
        if (reply['superseded'] == true) {
          _session = null;
          notifyListeners();
          return;
        }
      } catch (_) {
        if (!valid()) return;
        shared = false;
        unavailable = true;
      }
      if (!valid()) return;
      _pulse?.cancel();
      _pulse = Timer(const Duration(seconds: 25), _queue);
      notifyListeners();
    });
  }

  Future<void> _withdraw(String key) async {
    try {
      await request('activity_end', {'session': key});
    } catch (_) {
      // A failed stop is covered by the server's 60 second lease.
    }
  }

  Future<void> withdraw() async {
    _visible = false;
    _changed();
    await idle;
  }

  Future<({ActivityItem item, int ttl})?> read(String target) async {
    final owner = _owner;
    if (owner == null || owner == target) return null;
    final reply = await request('activity_read', {'target': target});
    if (owner != _owner) return null;
    final ttl = reply['ttl'];
    final item = ActivityItem.parse(reply['item']);
    if (item == null || ttl is! int || ttl < 1 || ttl > 60) return null;
    return (item: item, ttl: ttl);
  }

  @override
  void dispose() {
    _owner = null;
    feed.removeListener(_changed);
    _pulse?.cancel();
    super.dispose();
  }
}
