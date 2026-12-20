import '../watch_party/cloud_config.dart';
import '../watch_party/guild_directory.dart';
import '../watch_party/protocol.dart';
import '../watch_party/room_link.dart';

/// Only route IDs can enter through the OS. There is no arbitrary URL,
/// script, local relay, profile pairing or file-opening command here.
enum EriDestination {
  friend,
  friends,
  room,
  anime,
  post,
  music,
  catalog,
  accounts,
  discordGuild,
}

class EriLink {
  const EriLink(
    this.kind,
    this.value, {
    this.animeId,
    this.episode,
    this.musicId,
  });
  final EriDestination kind;
  final String value;
  final int? animeId, episode, musicId;
  bool get content =>
      kind == EriDestination.post ||
      (kind == EriDestination.anime && animeId != null);
  String get topic => kind == EriDestination.post
      ? 'p/$value'
      : 'a/$animeId${episode == null ? '' : '/$episode'}';
  String get shareUrl {
    if (kind == EriDestination.post) return '$partySite/post/$value';
    if (kind == EriDestination.music && musicId != null) {
      return _captioned('sameeri://music/$musicId?q=');
    }
    if (!content) throw StateError('Not a content link');
    return _captioned(
      '$partySite/anime/$animeId${episode == null ? '' : '/$episode'}?q=',
    );
  }

  String _captioned(String prefix) {
    final url = StringBuffer(prefix);
    for (final rune in value.trim().runes.take(130)) {
      final chunk = Uri.encodeComponent(String.fromCharCode(rune));
      if (url.length + chunk.length > 620) break;
      url.write(chunk);
    }
    return url.toString();
  }

  static int? parseMusicId(String? text) {
    if (text == null || !RegExp(r'^[1-9][0-9]{0,9}$').hasMatch(text)) {
      return null;
    }
    final id = int.parse(text);
    return id <= 2147483647 ? id : null;
  }

  static EriLink? music(String id, String caption) {
    final musicId = parseMusicId(id);
    if (musicId == null) return null;
    final label = caption.trim().isEmpty ? 'AnimeThemes #$id' : caption;
    final link = EriLink(EriDestination.music, label, musicId: musicId);
    return parse(link.shareUrl);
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

  /// Chat also accepts the plain code and the full invitation copied by Eri.
  /// Keep these formats out of the desktop protocol handler.
  static EriLink? parseChat(String input) {
    final text = input.trim();
    if (text.startsWith('sameeri://discord/') ||
        text.startsWith('sameeri://extension/') ||
        text.startsWith('sameeri://accounts/')) {
      return null;
    }
    final link = parse(text);
    if (link != null || text.length > PartyInvite.maxMessageLength) return link;
    if (text.startsWith('$partySite/')) {
      final path = text.substring(partySite.length);
      if (path == '/amigos' || path == '/amigos/') {
        return const EriLink(EriDestination.friends, '');
      }
      if (path == '/sala' || path == '/sala/') {
        return const EriLink(EriDestination.room, '');
      }
      // Public web links can omit the title. Resolve their AniList ID in Eri.
      final anime = RegExp(
        r'^/anime/([1-9][0-9]{0,7})(?:/([1-9][0-9]{0,4}))?$',
      ).firstMatch(path);
      if (anime != null) {
        return EriLink(
          EriDestination.anime,
          'AniList #${anime[1]}',
          animeId: int.parse(anime[1]!),
          episode: int.tryParse(anime[2] ?? ''),
        );
      }
    }
    final lobby = RoomLink.parse(text);
    if (lobby != null) return EriLink(EriDestination.room, lobby.code);
    final invite = PartyInvite.parse(text);
    if (invite == null || !invite.online) return null;
    return EriLink(EriDestination.room, invite.code);
  }

  static EriLink? parse(String input) {
    if (input.length > 620 || RegExp(r'[\x00-\x20\\]').hasMatch(input)) {
      return null;
    }
    const discord = 'sameeri://discord/';
    if (input.startsWith(discord)) {
      final ticket = GuildTicket.parse(input.substring(discord.length));
      return ticket == null
          ? null
          : EriLink(EriDestination.discordGuild, ticket.ticket);
    }
    // Only HTTPS anime links from the official site may carry the Discord
    // browser hint. The desktop protocol stays identical to shared links.
    if (input.startsWith('$partySite/anime/') && input.endsWith('&abrir=1')) {
      input = input.substring(0, input.length - '&abrir=1'.length);
    }
    final package = RegExp(
      r'^sameeri://extension/([a-zA-Z0-9][a-zA-Z0-9._-]{0,99})/([a-f0-9]{64})$',
    ).firstMatch(input);
    if (package != null &&
        !package[1]!.contains('..') &&
        !package[1]!.endsWith('.')) {
      return EriLink(EriDestination.catalog, '${package[1]}/${package[2]}');
    }
    final accounts = RegExp(
      r'^sameeri://accounts/(eri|anilist|tmdb|animethemes)$',
    ).firstMatch(input);
    if (accounts != null) return EriLink(EriDestination.accounts, accounts[1]!);
    if (input.startsWith('sameeri://sala/') ||
        input.startsWith('$partySite/')) {
      final lobby = RoomLink.parse(input);
      if (lobby != null) return EriLink(EriDestination.room, lobby.code);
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
    final music = RegExp(
      r'^sameeri://music/([1-9][0-9]{0,9})\?q=[^&#]+$',
    ).firstMatch(input);
    final musicId = parseMusicId(music?[1]);
    if (musicId != null ||
        RegExp(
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
          if (musicId != null) {
            return EriLink(EriDestination.music, title, musicId: musicId);
          }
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
