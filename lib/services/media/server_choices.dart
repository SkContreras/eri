import 'package:jiruhub/data/services/episode_playback_options.dart';

/// Only the explicit prefix before " · " identifies an audio group.
/// For example, "DubCloud" by itself is a server name.
abstract final class ServerChoices {
  static const delimiter = ' · ';

  static String group(String name) {
    final i = name.indexOf(delimiter);
    if (i < 1) return '';
    final label = name.substring(0, i).trim().toUpperCase();
    return switch (label) {
      'SUB' || 'SUBTITULADO' || 'SUBTITULADA' => 'SUB',
      'DUB' || 'DOBLADO' || 'DOBLADA' => 'DUB',
      'LAT' || 'LATINO' || 'ES-419' => 'Latino',
      'CAST' || 'CASTELLANO' || 'ES-ES' => 'Castellano',
      _ => label,
    };
  }

  static String label(String name) => group(name).isEmpty
      ? name : name.substring(name.indexOf(delimiter) + delimiter.length);

  static Map<String, List<String>> grouped(Iterable<String> names) {
    final groups = <String, List<String>>{};
    for (final name in names) {
      (groups[group(name)] ??= []).add(name);
    }
    return groups;
  }

  static Iterable<String> alternatives(Iterable<String> names, String first) =>
      names.where((n) => group(n) == group(first));

  /// Automatic recovery must not cycle through a failed mirror or change
  /// the audio track. Equal scores retain the extension's original order.
  static List<String> ranked(Iterable<String> names, String first, Set<String> failed,
      double Function(String) score) {
    final candidates = alternatives(names, first).where((n) => !failed.contains(n)).toList();
    final order = {for (final (i, name) in candidates.indexed) name: i};
    final scores = {for (final name in candidates) name: score(name)};
    candidates.sort((a, b) {
      final byScore = scores[b]!.compareTo(scores[a]!);
      return byScore != 0 ? byScore : order[a]!.compareTo(order[b]!);
    });
    return candidates.take(8).toList();
  }

  /// Optional cross-language choices stay in memory and out of HTTP headers,
  /// download retries, and the persisted settings.
  static bool _validServer(String value) {
    if (value.length > 8192 || !value.startsWith('https://') ||
        RegExp(r'[\x00-\x20\x7f"\\]').hasMatch(value) ||
        !EpisodePlaybackOptions.web(value)) return false;
    const localSuffixes = ['.localhost', '.local', '.internal', '.home', '.lan'];
    final uri = Uri.parse(value);
    return uri.port == 443 &&
        RegExp(r'^[a-z0-9-]+(?:\.[a-z0-9-]+)*\.[a-z]{2,63}$').hasMatch(uri.host) &&
        !localSuffixes.any(uri.host.endsWith);
  }

  static Map<String, String> read(Object? data) {
    if (data is! Map) return const {};
    final result = <String, String>{};
    for (final item in data.entries.take(40)) {
      final key = item.key, value = item.value;
      if (key is! String || key.trim().isEmpty || key.length > 72 ||
          RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]').hasMatch(key) ||
          value is! String || !_validServer(value)) {
        continue;
      }
      result[key] = value;
    }
    return result;
  }
}
