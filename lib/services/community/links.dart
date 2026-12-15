import '../watch_party/cloud_config.dart';
import '../watch_party/protocol.dart';

/// Only route IDs can enter through the OS. There is no arbitrary URL,
/// extension, local relay, profile pairing or file-opening command here.
enum EriDestination { friend, friends, room, anime, post }

class EriLink {
  const EriLink(this.kind, this.value, {this.animeId, this.episode});
  final EriDestination kind;
  final String value;
  final int? animeId, episode;
  bool get content =>
      kind == EriDestination.post ||
      (kind == EriDestination.anime && animeId != null);
  String get topic => kind == EriDestination.post
      ? 'p/$value'
      : 'a/$animeId${episode == null ? '' : '/$episode'}';
  String get shareUrl {
    if (kind == EriDestination.post) return '$partySite/post/$value';
    if (!content) throw StateError('Not a content link');
    final prefix =
        '$partySite/anime/$animeId${episode == null ? '' : '/$episode'}?q=';
    final url = StringBuffer(prefix);
    for (final rune in value.trim().runes.take(130)) {
      final chunk = Uri.encodeComponent(String.fromCharCode(rune));
      if (url.length + chunk.length > 620) break;
      url.write(chunk);
    }
    return url.toString();
  }

  static EriLink? title(int? id, String title, [int? episode]) {
    if (id == null ||
        id < 1 ||
        id > 99999999 ||
        (episode != null && (episode < 1 || episode > 99999)))
      return null;
    final link = EriLink(
      EriDestination.anime,
      title,
      animeId: id,
      episode: episode,
    );
    return parse(link.shareUrl);
  }

  static final _code = RegExp(r'^[0-9a-f]{12}$', caseSensitive: false);
  static final _alias = RegExp(r'^[a-z0-9][a-z0-9_]{2,23}$');
  static bool validAlias(String value) =>
      _alias.hasMatch(value) && !_code.hasMatch(value);

  static String friendUrl(String? alias, String code) =>
      '$partySite/u/${alias ?? code}';

  static String? friendTarget(String input) {
    var text = input.trim();
    for (final prefix in const ['$partySite/u/', 'sameeri://u/']) {
      if (text.startsWith(prefix)) {
        text = text.substring(prefix.length);
        break;
      }
    }
    if (text.startsWith('@')) text = text.substring(1);
    if (_code.hasMatch(text)) return text.toUpperCase();
    text = text.toLowerCase();
    return validAlias(text) ? '@$text' : null;
  }

  static EriLink? parse(String input) {
    if (input.length > 620 || RegExp(r'[\x00-\x20\\]').hasMatch(input)) {
      return null;
    }
    if (input.startsWith('sameeri://sala/') ||
        input.startsWith('$partySite/')) {
      final room = PartyInvite.parse(input);
      if (room != null && room.online) {
        return EriLink(EriDestination.room, room.code);
      }
    }
    if (input.startsWith('sameeri://u/') || input.startsWith('$partySite/u/')) {
      final target = friendTarget(input);
      if (target != null) return EriLink(EriDestination.friend, target);
    }
    if (input == 'sameeri://amigos/' || input == 'sameeri://amigos') {
      return const EriLink(EriDestination.friends, '');
    }
    final route = input.startsWith('$partySite/')
        ? 'sameeri://${input.substring(partySite.length + 1)}'
        : input;
    final post = RegExp(
      r'^sameeri://post/([1-9][0-9]{0,9})$',
    ).firstMatch(route);
    if (post != null && int.parse(post[1]!) <= 2147483647)
      return EriLink(EriDestination.post, post[1]!);
    if (RegExp(
      r'^sameeri://anime/[1-9][0-9]{0,7}(/[1-9][0-9]{0,4})?\?q=[^&#]+$',
    ).hasMatch(route)) {
      try {
        final uri = Uri.parse(route);
        final title = uri.queryParameters['q']?.trim();
        if (title != null &&
            title.isNotEmpty &&
            title.runes.length <= 130 &&
            !RegExp(
              r'[:][/][/]|[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]',
            ).hasMatch(title)) {
          return EriLink(
            EriDestination.anime,
            title,
            animeId: int.parse(uri.pathSegments.first),
            episode: uri.pathSegments.length == 2
                ? int.parse(uri.pathSegments.last)
                : null,
          );
        }
      } on FormatException {
        return null;
      }
    }
    return null;
  }
}
