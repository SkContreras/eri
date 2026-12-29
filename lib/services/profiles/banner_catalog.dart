import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/data/services/favorite_releases.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/services/community/links.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/public_cover_request.dart';

/// The catalog only sees an explicitly selected title or its verified release.
/// Local sources and extension headers never leave the device.
typedef BannerFavorite = ({String title, int? releaseId});

/// A title is display text, not a link. Validate the optional parallel list
/// without shifting subsequent releases if a reference is missing or invalid.
Map<String, int> profileFavoriteIds(List<String> titles, Object? raw) {
  if (raw is! List || raw.length != titles.length || raw.length > 8) return {};
  return {
    for (final (i, title) in titles.indexed)
      if (raw[i] case final int id when id > 0 && id <= 99999999) title: id,
  };
}

typedef LibraryAnime = ({
  String title,
  int? releaseId,
  String? cover,
  String package,
  String url,
});

/// In-memory destination constructed from this device's library only.
/// Neither serialized nor accepted by the external deep link parser.
class LocalFavoriteLink extends EriLink {
  LocalFavoriteLink(this.local)
    : super(EriDestination.anime, local.title, animeId: local.releaseId);
  final LibraryAnime local;
}

Future<List<LibraryAnime>> bannerFavorites() async {
  final rows = await DatabaseService.getFavoritesByType(
    type: ExtensionType.bangumi,
    limit: 80,
  );
  FavoriteReleases releases;
  try {
    releases = await FavoriteReleases.load(rows);
  } catch (_) {
    releases = const FavoriteReleases();
  }
  return [
    for (final row in rows)
      if (row.title.trim().isNotEmpty && row.title.length <= 200)
        (
          title: row.title.trim(),
          releaseId: releases.release(row),
          cover: PublicCoverRequest.url(row.cover),
          package: row.package,
          url: row.url,
        ),
  ];
}

class BannerMatch {
  const BannerMatch({
    required this.title,
    required this.id,
    this.year,
    this.banner,
    this.poster,
    this.thumbnail,
    this.card,
  });

  final String title;
  final int id;
  final int? year;
  final Uri? banner, poster, thumbnail, card;

  static final _path = RegExp(
    r'^/file/anilistcdn/media/anime/(banner|cover/(?:small|medium|large|extraLarge))/'
    r'(?:bx|nx|b|n)?([1-9]\d{0,8})(?:-[a-zA-Z0-9_-]{1,96})?\.(?:jpg|jpeg|png|webp)$',
  );

  static bool trusted(Uri uri, {int? id, bool? banner}) {
    if (uri.scheme != 'https' ||
        !const {'s4.anilist.co', 's.anilist.co'}.contains(uri.host) ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort ||
        uri.hasQuery ||
        uri.hasFragment) {
      return false;
    }
    final match = _path.firstMatch(uri.path);
    return match != null &&
        (id == null || match[2] == '$id') &&
        (banner == null || (match[1] == 'banner') == banner);
  }

  static BannerMatch? parse(Map<Object?, Object?> row) {
    final id = row['id'];
    final titles = row['title'];
    if (id is! int || id <= 0 || row['isAdult'] != false || titles is! Map) {
      return null;
    }
    final name = [titles['romaji'], titles['english'], titles['native']]
        .whereType<String>()
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty && s.length <= 300)
        .firstOrNull;
    if (name == null) return null;
    Uri? url(Object? raw, {bool banner = false}) {
      if (raw is! String || raw.length > 512) return null;
      final uri = Uri.tryParse(raw);
      return uri != null && trusted(uri, id: id, banner: banner) ? uri : null;
    }

    final covers = row['coverImage'];
    final banner = url(row['bannerImage'], banner: true);
    final thumbnail = covers is Map ? url(covers['medium']) : null;
    final card = covers is Map ? url(covers['large']) : null;
    final poster = covers is Map
        ? url(covers['extraLarge']) ?? card ?? thumbnail
        : null;
    if (banner == null && poster == null) return null;
    final year = row['seasonYear'];
    return BannerMatch(
      id: id,
      title: name,
      year: year is int && year >= 1900 && year <= 2200 ? year : null,
      banner: banner,
      poster: poster,
      thumbnail: thumbnail,
      card: card ?? poster,
    );
  }
}

abstract interface class BannerCatalog {
  bool get enabled;
  String get name;
  Stream<bool> get permissions;
  Future<List<LibraryAnime>> library();
  Future<List<BannerMatch>> byId(Set<int> ids, CancelToken cancel);
  Future<List<BannerMatch>> search(BannerFavorite favorite, CancelToken cancel);
  Future<Uint8List> image(Uri uri, CancelToken cancel);
}

class AniListBannerCatalog implements BannerCatalog {
  const AniListBannerCatalog();

  @override
  String get name => 'AniList';

  @override
  Future<List<LibraryAnime>> library() => bannerFavorites();

  @override
  bool get enabled {
    try {
      return AnimeDiscovery.metadataEnabled;
    } catch (_) {
      return false;
    }
  }

  @override
  Stream<bool> get permissions {
    try {
      return JiruHubStorage.settings
          .watch(key: SettingKey.homeMetadata)
          .map((event) => event.value == true);
    } catch (_) {
      return const Stream.empty();
    }
  }

  @override
  Future<List<BannerMatch>> search(
    BannerFavorite favorite,
    CancelToken cancel,
  ) => _lookup(
    cancel,
    title: favorite.title,
    ids: {if (favorite.releaseId != null) favorite.releaseId!},
  );

  @override
  Future<List<BannerMatch>> byId(Set<int> ids, CancelToken cancel) =>
      _lookup(cancel, ids: ids);

  Future<List<BannerMatch>> _lookup(
    CancelToken cancel, {
    String? title,
    required Set<int> ids,
  }) async {
    if (!enabled || cancel.isCancelled || (title == null && ids.isEmpty)) {
      return const [];
    }
    final rows = await AnimeDiscovery.profileArtwork(
      title: title,
      ids: ids,
      cancel: cancel,
    );
    if (!enabled || cancel.isCancelled) return const [];
    final seen = <int>{};
    return [
      for (final row in rows.take(8))
        if (BannerMatch.parse(row) case final match?)
          if (seen.add(match.id)) match,
    ];
  }

  static const maxBytes = 12 * 1024 * 1024;
  static final _http = Dio(
    BaseOptions(
      followRedirects: false,
      maxRedirects: 0,
      connectTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 8),
      responseType: ResponseType.stream,
      receiveDataWhenStatusError: false,
    ),
  );

  @override
  Future<Uint8List> image(Uri uri, CancelToken cancel) async {
    if (!enabled || cancel.isCancelled || !BannerMatch.trusted(uri)) {
      throw const FormatException('source');
    }
    final response = await _http.getUri<ResponseBody>(uri, cancelToken: cancel);
    final body = response.data;
    if (body == null) throw const FormatException('source');
    return readImage(body, cancel);
  }

  static Future<Uint8List> readImage(
    ResponseBody body,
    CancelToken cancel,
  ) async {
    final mime = body.headers[Headers.contentTypeHeader]?.firstOrNull
        ?.split(';')
        .first
        .trim()
        .toLowerCase();
    final length = int.tryParse(
      body.headers[Headers.contentLengthHeader]?.firstOrNull ?? '',
    );
    if (body.statusCode != 200 ||
        !const {'image/jpeg', 'image/png', 'image/webp'}.contains(mime) ||
        (length != null && length > maxBytes)) {
      await body.stream.listen(null, onError: (_) {}).cancel();
      throw const FormatException('source');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in body.stream) {
      if (cancel.isCancelled) throw const FormatException('cancelled');
      if (bytes.length + chunk.length > maxBytes) {
        throw const FormatException('size');
      }
      bytes.add(chunk);
    }
    if (bytes.isEmpty || cancel.isCancelled) {
      throw const FormatException('source');
    }
    return bytes.takeBytes();
  }
}
