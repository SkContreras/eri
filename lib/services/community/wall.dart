import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:jiruhub/data/services/news_extension.dart';
import 'package:jiruhub/services/profiles/vault.dart';

enum WallFilter { all, following, friends, news, saved }

/// Never identify authors by nickname or invitation code.
class WallPost {
  WallPost(this.row);
  final Json row;
  int get id => row['id'] as int;
  String get author => row['name'] as String;
  String get text => row['text'] as String;
  bool get friend => row['isFriend'] == true;
  bool get mine => row['mine'] == true;
  String? get authorKey {
    final key = row['authorKey'];
    return key is String && RegExp(r'^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$').hasMatch(key)
        ? key : null;
  }
  static bool valid(Json row) => row['topic'] == 'feed' && row['id'] is int &&
      (row['id'] as int) > 0 && row['name'] is String && row['text'] is String;
}

/// Values are local to the active Eri profile and forum identity. Store only
/// opaque references for posts, so deleted or reported content stays hidden.
class WallPrefs {
  WallPrefs(this.owner);
  final String? owner;
  String get key => 'wall-v1-' + sha256.convert(utf8.encode(owner ?? 'guest')).toString();
  final following = <String, String>{};
  final savedPosts = <int>{};
  final savedNews = <Uri, NewsStory>{};
  final disabled = <String>{};
  final _read = <String>{};
  static const _limit = 500;
  bool unreadFirst = true;

  // Keep the current card in place when the reader is closed. Use the
  // latest read state when the user next refreshes or changes filters.
  Set<String>? _readAtOpen;
  void holdOrder() => _readAtOpen ??= Set.of(_read);
  void resumeOrder() => _readAtOpen = null;

  bool hasRead(NewsStory story) => _read.contains(story.readId);
  void markRead(NewsStory story, {bool read = true}) {
    _read.remove(story.readId);
    if (read) _read.add(story.readId);
    if (_read.length > _limit) _read.remove(_read.first);
  }

  void restore(Object? raw, List<NewsExtension> sources) {
    if (raw is! Map) return;
    unreadFirst = raw['unreadFirst'] != false;
    if (raw['read'] case final List<dynamic> ids) {
      _read.addAll(ids.reversed.whereType<String>().where((s) => s.length == 64)
          .take(_limit).toList().reversed);
    }
    if (raw['authors'] case final Map<dynamic,dynamic> map) {
      for (final e in map.entries) {
        if (e.key is String && e.value is String) following[e.key as String] = e.value as String;
      }
    }
    if (raw['posts'] case final List<dynamic> posts) savedPosts.addAll(posts.whereType<int>());
    if (raw['disabled'] case final List<dynamic> sites) disabled.addAll(sites.whereType<String>());
    if (raw['links'] case final List<dynamic> links) {
      for (final row in links.whereType<Map<dynamic,dynamic>>()) {
        if (row['title'] is! String || row['url'] is! String) continue;
        final source = sources.where((s) => s.home.host == row['host']).firstOrNull;
        if (source == null) continue;
        final uri = source.resolve(row['url'] as String);
        if (uri == null || uri.path == '/') continue;
        savedNews[uri] = NewsStory(source, row['title'] as String, uri, null,
            DateTime.tryParse(row['date']?.toString() ?? ''), dayOnly: row['dayOnly'] == true);
      }
    }
  }

  Json toJson() => {
    'read': _read.toList(),
    'unreadFirst': unreadFirst,
    'authors': Map<String, String>.of(following),
    'posts': savedPosts.toList(),
    'disabled': disabled.toList(),
    'links': [for (final story in savedNews.values)
      {'host': story.source.home.host, 'url': story.url.toString(),
        'title': story.title, 'date': story.date?.toIso8601String(), 'dayOnly': story.dayOnly}],
  };

  bool enabled(NewsExtension source) => !disabled.contains(source.home.host);
  bool follows(WallPost p) => p.authorKey != null && following.containsKey(p.authorKey);

  // Pool downloaded headlines before applying the combined page size.
  // Otherwise an old outlet can displace newer items hidden on page one.
  List<NewsStory> _ordered(Iterable<NewsFeed> sources, bool Function(String) matches) {
    var limit = 0;
    final candidates = <NewsStory>[];
    for (final feed in sources) {
      limit += feed.visible;
      for (final story in feed.articles.values) {
        if (matches([story.source.name, story.title, story.summary, story.category].join(' '))) {
          candidates.add(story);
        }
      }
    }
    final ordered = candidates.indexed.toList();
    ordered.sort((a, b) {
      final x = a.$2.date, y = b.$2.date;
      if (x == null && y != null) return 1;
      if (x != null && y == null) return -1;
      final byTime = x == null || y == null ? 0 : y.compareTo(x);
      return byTime != 0 ? byTime : a.$1.compareTo(b.$1);
    });

    // Keep the newest copy even if an older duplicate is still unread.
    final links = <String>{}, headlines = <String>{};
    final result = <NewsStory>[], readToday = <NewsStory>[];
    final read = _readAtOpen ?? _read;
    DateTime? day;
    for (final (_, story) in ordered) {
      if (!links.add(story.linkKey)) continue;
      if (story.headlineKey.isNotEmpty && !headlines.add(story.headlineKey)) continue;
      final date = story.date?.toLocal();
      final nextDay = date == null ? null : DateTime(date.year, date.month, date.day);
      if (day != nextDay) {
        result.addAll(readToday);
        readToday.clear();
        day = nextDay;
      }
      if (result.length >= limit) break;
      if (unreadFirst && read.isNotEmpty && read.contains(story.readId)) {
        readToday.add(story);
      } else {
        result.add(story);
      }
    }
    result.addAll(readToday);
    if (result.length > limit) result.length = limit;
    return result;
  }

  List<Object> mix(Iterable<WallPost> posts, List<NewsFeed> feeds,
      WallFilter filter, String query, NewsExtension? only) {
    final q = query.trim().toLowerCase();
    bool matches(String text) => text.toLowerCase().contains(q);
    final recent = <WallPost>[], public = <WallPost>[];
    if (filter != WallFilter.news && only == null) {
      for (final p in posts) {
        if (!matches(p.author + ' ' + p.text)) continue;
        if (filter == WallFilter.friends && !p.friend) continue;
        if (filter == WallFilter.following && !follows(p)) continue;
        if (filter == WallFilter.saved && !savedPosts.contains(p.id)) continue;
        (p.mine || p.friend || follows(p) ? recent : public).add(p);
      }
    }
    final stories = <NewsStory>[];
    if (filter == WallFilter.saved) {
      stories.addAll(savedNews.values.toList().reversed.where((s) =>
          matches([s.source.name, s.title, s.summary, s.category].join(' '))));
    } else if (filter == WallFilter.all || filter == WallFilter.news) {
      stories.addAll(_ordered(feeds.where((f) => enabled(f.source) &&
          (only == null || only == f.source)), matches));
    }
    final news = stories.iterator;
    final social = recent.followedBy(public).iterator;
    final result = <Object>[];
    while (true) {
      final count = result.length;
      if (social.moveNext()) result.add(social.current);
      if (news.moveNext()) result.add(news.current);
      if (count == result.length) break;
    }
    return result;
  }

  // Derive topics only from available content. No invented ranks, dates or counts.
  List<String> topics(Iterable<Object> items) {
    final counts = <String, int>{};
    for (final item in items) {
      final tags = <String>{};
      final text = item is NewsStory ? item.title : (item as WallPost).text;
      if (item is NewsStory && item.category.isNotEmpty) tags.add(item.category);
      for (final match in RegExp(r'#[\p{L}\p{N}_]{2,35}', unicode: true).allMatches(text)) {
        tags.add(match.group(0)!);
      }
      for (final tag in tags) {
        counts[tag] = (counts[tag] ?? 0) + 1;
      }
    }
    // Prefer the plain category when a hashtag names the same topic.
    // A search for Cine includes both Cine and #Cine.
    for (final tag in counts.keys.where((s) => s.startsWith('#')).toList()) {
      final category = counts.keys.where((s) =>
          s.toLowerCase() == tag.substring(1).toLowerCase()).firstOrNull;
      if (category != null) {
        counts[category] = counts[category]! + counts.remove(tag)!;
      }
    }
    final ranked = counts.keys.toList()..sort((a,b) =>
        counts[a] == counts[b] ? a.compareTo(b) : counts[b]!.compareTo(counts[a]!));
    return ranked.take(6).toList();
  }
}
