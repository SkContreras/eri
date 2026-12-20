import 'package:jiruhub/edition.dart';
import 'dart:convert';

import 'package:dart_discord_presence/dart_discord_presence.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/services/community/links.dart';
import 'package:jiruhub/services/watch_party/cloud_config.dart';
import 'package:jiruhub/services/watch_party/room_link.dart';

/// A single Hive value makes changes to consent and application ID atomic.
/// A distributor may supply the public ID in a build without enabling sharing.
class DiscordOptions {
  // Public Discord application identifier. It does not authorize sharing.
  static const eriId = '1581540769599193150';
  static const installUrl =
      'https://discord.com/oauth2/authorize?client_id=$eriId&integration_type=1&scope=applications.commands';
  static const buildId = String.fromEnvironment(
    'ERI_DISCORD_APPLICATION_ID',
    defaultValue: eriId,
  );

  const DiscordOptions({
    this.applicationId = buildId,
    this.enabled = false,
    this.details = true,
    this.artwork = true,
    this.links = true,
    this.downloads = false,
  });

  final String applicationId;
  final bool enabled, details, artwork, links, downloads;
  static bool validId(String id) =>
      RegExp(r'^[1-9][0-9]{16,19}$').hasMatch(id) &&
      BigInt.parse(id).bitLength <= 64;
  bool get active => enabled && validId(applicationId);

  factory DiscordOptions.read(Object? value) {
    if (value is! Map) return const DiscordOptions();
    final id = value['id'];
    if (id is! String || (id.isNotEmpty && !validId(id))) {
      return const DiscordOptions();
    }
    return DiscordOptions(
      applicationId: id,
      enabled: id.isNotEmpty && value['enabled'] == true,
      details: value['details'] == true,
      artwork: value['artwork'] == true,
      links: value['links'] != false,
      downloads: value['downloads'] == true,
    );
  }

  Map<String, Object> toMap() => {
    'id': applicationId,
    'enabled': active,
    'details': details,
    'artwork': artwork,
    'links': links,
    'downloads': downloads,
  };

  DiscordOptions copyWith({
    String? applicationId,
    bool? enabled,
    bool? details,
    bool? artwork,
    bool? links,
    bool? downloads,
  }) => DiscordOptions(
    applicationId: applicationId ?? this.applicationId,
    enabled: applicationId != null && applicationId != this.applicationId
        ? false
        : enabled ?? this.enabled,
    details: details ?? this.details,
    artwork: artwork ?? this.artwork,
    links: links ?? this.links,
    downloads: downloads ?? this.downloads,
  );
}

/// Only presentation data crosses this boundary. No watch URLs, headers,
/// local paths, extension IDs, account data or episode group indices.
class DiscordEpisode {
  const DiscordEpisode({
    required this.title,
    required this.episode,
    this.season,
    this.animeId,
    this.episodeNumber,
    this.canSearch = false,
    this.cover,
    this.window,
  });

  final String title, episode;
  final int? season, animeId, episodeNumber;
  final bool canSearch;
  final String? cover;
  final EpisodePlaybackWindow? window;

  static final _season = RegExp(
    r'\b(?:season|temporada|s)\s*(\d{1,3})\b|\b(\d{1,3})(?:st|nd|rd|th)\s+season\b',
    caseSensitive: false,
  );
  static int? seasonFrom(String text) {
    final match = _season.firstMatch(text);
    return match == null ? null : int.tryParse(match[1] ?? match[2]!);
  }

  factory DiscordEpisode.online({
    required String title,
    required ExtensionEpisode source,
    String? cover,
    ExtensionEpisodeGroup? group,
    UnifiedEpisodeCatalog? catalog,
    CanonicalEpisodeKey? key,
    int? animeId,
    EpisodePlaybackWindow? window,
  }) {
    final verified = window?.key ?? key;
    final mapped = verified == null ? null : catalog?.episodeFor(verified);
    final section = mapped == null
        ? null
        : catalog?.sections.where((s) => s.id == mapped.section).firstOrNull;
    final ordinal = verified == null
        ? EpisodeOrdinal.read(
            source,
            specialGroup:
                group?.seasonNumber == 0 ||
                RegExp(
                  r'\b(?:specials?|especiales?|ova|oad)\b',
                  caseSensitive: false,
                ).hasMatch(group?.title ?? ''),
          )
        : EpisodeOrdinal.fromKey(verified.number);
    return DiscordEpisode(
      title: title,
      episode: mapped?.displayNumber ?? ordinal?.label ?? source.name,
      animeId: verified?.releaseId ?? animeId,
      episodeNumber: ordinal?.regularNumber,
      canSearch: true,
      season:
          section?.season ??
          group?.seasonNumber ??
          seasonFrom(group?.title ?? '') ??
          seasonFrom(title),
      cover: publicCover(mapped?.release.cover) ?? publicCover(cover),
      window: window,
    );
  }

  factory DiscordEpisode.download(String title, String episode, String group) =>
      DiscordEpisode(
        title: title,
        episode: EpisodeOrdinal.parse(episode)?.label ?? episode,
        season: seasonFrom(group) ?? seasonFrom(title),
      );

  // Public catalogue artwork only. Never strip a signed query and forward
  // the remaining path, or ask an extension to fetch a second image.
  static String? publicCover(String? raw) {
    if (raw == null || raw.length > 256) return null;
    final uri = Uri.tryParse(raw);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.authority != uri.host ||
        !const {
          's4.anilist.co',
          's.anilist.co',
          'cdn.myanimelist.net',
          'image.tmdb.org',
          'media.kitsu.io',
          if (!isStoreEdition) 'cdn.animeflv.net',
          if (!isStoreEdition) 'www3.animeflv.net',
        }.contains(uri.host)) {
      return null;
    }
    if (!RegExp(
      r'^/[\w./-]+\.(?:png|jpe?g|webp|avif)$',
      caseSensitive: false,
    ).hasMatch(uri.path)) {
      return null;
    }
    return uri.toString();
  }

  static String _safe(String text, int limit) {
    final trimmed = text.trim().replaceAll(RegExp(r'[\x00-\x1f\x7f\s]+'), ' ');
    if (RegExp(
      r'://|www\.|^/|\\|[?&]\w+=|ERI(?:[DG]?1|2)\.|[\u202a-\u202e\u2066-\u2069]',
      caseSensitive: false,
    ).hasMatch(trimmed)) {
      return '';
    }
    final result = StringBuffer();
    var bytes = 0;
    for (final rune in trimmed.runes) {
      bytes += utf8.encode(String.fromCharCode(rune)).length;
      if (bytes > limit) break;
      result.writeCharCode(rune);
    }
    return result.toString();
  }

  int seconds(Duration physical) =>
      window?.segment.canonicalPosition(physical.inSeconds) ??
      physical.inSeconds;
  int duration(Duration physical) =>
      window?.binding.canonicalDuration ?? physical.inSeconds;

  static String _clock(int seconds) =>
      '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, "0")}';

  bool canLink(DiscordOptions options) =>
      options.active &&
      options.details &&
      options.links &&
      _safe(title, 120).isNotEmpty &&
      (canSearch || animeId != null) &&
      partySite.startsWith('https://');

  List<DiscordButton> _actions(String caption, RoomActivity? room, bool es) {
    final anime = EriLink.title(animeId, caption);
    final part = episodeNumber == null
        ? null
        : EriLink.title(animeId, caption, episodeNumber);
    final available = room != null && room.people > 0 && room.people < 11;
    // In a room the episode hand-off also has a "Ver anime" action. This
    // keeps the two Discord buttons useful without publishing a private code.
    final result = <DiscordButton>[
      if (available)
        DiscordButton(
          label: room.link.approval
              ? (es ? 'Solicitar unirse' : 'Request to join')
              : (es ? 'Unirse a la sala' : 'Join room'),
          url: room.link.url,
        ),
      if ((!available || part == null) && anime != null)
        DiscordButton(
          label: es ? 'Ver anime' : 'View anime',
          url: '${anime.shareUrl}&abrir=1',
        ),
      if (part != null)
        DiscordButton(
          label: es ? 'Ver episodio' : 'Watch episode',
          url: '${part.shareUrl}&abrir=1',
        ),
      if (anime == null && canSearch)
        DiscordButton(
          label: es ? 'Buscar anime' : 'Find anime',
          url: '$partySite/?q=${Uri.encodeComponent(caption)}',
        ),
    ]..removeWhere((button) => button.url.length > 512);
    if (result.length < 2 && '$partySite/instalar'.length <= 512) {
      result.add(
        DiscordButton(
          label: es ? 'Instalar Eri' : 'Install Eri',
          url: '$partySite/instalar',
        ),
      );
    }
    return result;
  }

  DiscordPresence render(
    DiscordOptions options,
    PresenceTime time, {
    required bool es,
    RoomActivity? room,
  }) {
    final safeTitle = options.details ? _safe(title, 120) : '';
    final show = safeTitle.isNotEmpty;
    final image = show && options.artwork ? publicCover(cover) : null;
    final name = show ? _safe(episode, 42) : '';
    final pieces = <String>[
      if (show && season != null) '${es ? "T" : "S"}$season',
      if (name.isNotEmpty)
        if (RegExp(r'^(?:S?\d+)(?:[.+]\d+)*$').hasMatch(name))
          'Ep. $name'
        else
          name,
      if (time.waiting)
        (es ? 'Esperando a la sala' : 'Waiting for the room')
      else if (time.buffering)
        (es ? 'Cargando' : 'Buffering')
      else if (time.playing)
        (es ? 'Reproduciendo' : 'Playing')
      else
        (es ? 'En pausa' : 'Paused'),
      if (show && !time.playing && time.total > 0)
        '${_clock(time.position)} / ${_clock(time.total)}',
    ];
    final actions = canLink(options) ? _actions(safeTitle, room, es) : null;
    if (room != null &&
        actions?.any((button) => button.url == room.link.url) == true) {
      final count = '${es ? "Sala" : "Room"} ${room.people}/11';
      if (utf8.encode([...pieces, count].join(' · ')).length <= 128) {
        pieces.add(count);
      }
    }
    return DiscordPresence(
      buttons: actions?.isNotEmpty == true ? actions : null,
      type: DiscordActivityType.watching,
      details: show
          ? safeTitle
          : (es ? 'Viendo un episodio' : 'Watching an episode'),
      state: _safe(pieces.join(' · '), 128),
      largeAsset: image == null
          ? null
          : DiscordAsset.fromUrl(image, text: safeTitle),
      timestamps: !show || !time.playing || time.total <= 0
          ? null
          : DiscordTimestamps(
              start: time.start,
              end: time.start + (time.total / time.rate).ceil(),
            ),
    );
  }
}

/// Timestamps let Discord advance the clock without periodic presence writes.
class PresenceTime {
  PresenceTime({
    required this.playing,
    this.buffering = false,
    this.waiting = false,
    required int seconds,
    required int duration,
    required double speed,
    required int now,
  }) : total = duration.clamp(0, 604800).toInt(),
       rate = speed.isFinite && speed >= .1 && speed <= 16 ? speed : 1 {
    position = seconds.clamp(0, total > 0 ? total : 604800).toInt();
    start = now - (position / rate).round();
  }
  final bool playing, buffering, waiting;
  final int total;
  final double rate;
  late final int position, start;

  bool sameDisplay(PresenceTime other, {required bool details}) {
    if (playing != other.playing ||
        buffering != other.buffering ||
        waiting != other.waiting) {
      return false;
    }
    if (!details) return true;
    if (total != other.total || rate != other.rate) return false;
    return playing
        ? (start - other.start).abs() <= 2
        : position == other.position;
  }
}
