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

  void restore(Object? raw, List<NewsExtension> sources) {
    if (raw is! Map) return;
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
            DateTime.tryParse(row['date']?.toString() ?? ''));
      }
    }
  }

  Json toJson() => {
    'authors': Map<String, String>.of(following),
    'posts': savedPosts.toList(),
    'disabled': disabled.toList(),
    'links': [for (final story in savedNews.values)
      {'host': story.source.home.host, 'url': story.url.toString(),
        'title': story.title, 'date': story.date?.toIso8601String()}],
  };

  bool enabled(NewsExtension source) => !disabled.contains(source.home.host);
  bool follows(WallPost p) => p.authorKey != null && following.containsKey(p.authorKey);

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
      stories.addAll(savedNews.values.toList().reversed);
    } else if (filter == WallFilter.all || filter == WallFilter.news) {
      final queues = feeds.where((f) => enabled(f.source) &&
          (only == null || only == f.source)).map((f) => f.items.iterator).toList();
      while (queues.isNotEmpty) {
        for (final it in queues.toList()) {
          if (it.moveNext()) {
            stories.add(it.current);
          } else {
            queues.remove(it);
          }
        }
      }
    }
    final news = stories.where((s) =>
        matches([s.source.name, s.title, s.summary, s.category].join(' '))).iterator;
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
