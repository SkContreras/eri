import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/models/featured.dart';

/// Feedback addressed to a known ID must not bleed into another season that
/// happens to share a title. Unbound legacy title votes remain usable.
class RecommendationFeedback {
  static Set<String> titleKeys(Featured item) => {
    for (final title in [item.title, ...item.artworkAliases])
      if (AnimeDiscovery.normalize(title).isNotEmpty)
        'title:${AnimeDiscovery.normalize(title)}',
  };

  static Map<dynamic, dynamic>? latest(
    Map<dynamic, dynamic> feedback,
    Featured item,
  ) {
    Map<dynamic, dynamic>? selected;
    for (final key in [
      ...titleKeys(item),
      if (item.anilistId != null) item.anilistId.toString(),
    ]) {
      final row = feedback[key];
      if (row is! Map ||
          !const {'hide', 'similar', 'later'}.contains(row['action']))
        continue;
      final at = row['at'] is int ? row['at'] as int : 0;
      final previous = selected?['at'] is int ? selected!['at'] as int : 0;
      if (selected == null || at >= previous) selected = row;
    }
    return selected;
  }

  static bool isHidden(
    Map<dynamic, dynamic> feedback,
    Featured item,
    DateTime now,
  ) {
    final row = latest(feedback, item);
    if (row?['action'] == 'hide') return true;
    final at = row?['at'];
    if (row?['action'] != 'later' || at is! int) return false;
    try {
      final age = now.difference(DateTime.fromMillisecondsSinceEpoch(at));
      return !age.isNegative && age < const Duration(days: 7);
    } on RangeError {
      return false;
    }
  }

  static void rate(Map<dynamic, dynamic> updated, String title, int choice, DateTime now) {
    final key = AnimeDiscovery.normalize(title);
    if (key.isEmpty || choice < -1 || choice > 10) return;
    if (choice == 0) {
      updated.remove(key);
    } else {
      updated[key] = {
        'title': title,
        if (choice > 0) 'score': choice,
        'dropped': choice == -1,
        'at': now.millisecondsSinceEpoch,
      };
    }
  }

  static void replace(
    Map<dynamic, dynamic> feedback,
    Featured item,
    String action,
    DateTime now,
  ) {
    if (!const {'hide', 'similar', 'later'}.contains(action)) return;
    // A new vote resolves legacy votes for this same title; votes addressed to
    // other IDs are deliberately left intact.
    for (final key in titleKeys(item)) {
      feedback.remove(key);
    }
    final id =
        item.anilistId?.toString() ??
        'title:${AnimeDiscovery.normalize(item.title)}';
    feedback.remove(id);
    feedback[id] = {
      'action': action,
      'at': now.millisecondsSinceEpoch,
      'title': item.title,
      'aliases': item.artworkAliases,
      'genres': item.genres,
    };
    while (feedback.length > 200) {
      feedback.remove(feedback.keys.first);
    }
  }
}
