import '../watch_party/cloud_config.dart';
import '../watch_party/protocol.dart';

/// Only route IDs can enter through the OS. There is no arbitrary URL,
/// extension, local relay, profile pairing or file-opening command here.
enum EriDestination { friend, friends, room, anime }

class EriLink {
  const EriLink(this.kind, this.value, {this.animeId});
  final EriDestination kind;
  final String value;
  final int? animeId;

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
    if (RegExp(
      r'^sameeri://anime/[1-9][0-9]{0,7}\?q=[^&#]+$',
    ).hasMatch(input)) {
      try {
        final uri = Uri.parse(input);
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
            animeId: int.parse(uri.pathSegments.single),
          );
        }
      } on FormatException {
        return null;
      }
    }
    return null;
  }
}
