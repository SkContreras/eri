import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/providers/hero_tmdb_synopsis.dart';
import 'package:jiruhub/models/featured.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/widgets/home/featured_hero.dart' show featuredHeroOverview;

class _Settings extends Fake implements Box<dynamic> {
  final entriesByKey = <String, dynamic>{};
  @override
  dynamic get(dynamic key, {dynamic defaultValue}) => entriesByKey[key] ?? defaultValue;
}

void main() {
  test('Spanish synopsis uses the credential and the relevant online permission with images off', () {
    final settings = _Settings();
    JiruHubStorage.settings = settings;
    const local = Featured(title: 'Local', overview: '', meta: [], backdrop: '', reason: '', match: null);
    const remote = Featured(title: 'Remoto', overview: '', meta: [], backdrop: '', reason: '', match: null, anilistId: 1);
    settings.entriesByKey.addAll({
      SettingKey.tmdbKey: '0' * 32,
      SettingKey.homeTmdbArtwork: false,
      SettingKey.homeOnlineDiscovery: true,
      SettingKey.homeMetadata: false,
    });
    expect(HeroTmdbSynopsis.permitted(remote, 'es-MX'), isTrue);
    expect(HeroTmdbSynopsis.permitted(local, 'es'), isFalse);
    settings.entriesByKey[SettingKey.homeMetadata] = true;
    expect(HeroTmdbSynopsis.permitted(local, 'es'), isTrue);
    expect(HeroTmdbSynopsis.permitted(local, 'en'), isFalse);
    settings.entriesByKey[SettingKey.homeOnlineDiscovery] = false;
    expect(HeroTmdbSynopsis.permitted(remote, 'es'), isFalse);
    settings.entriesByKey[SettingKey.tmdbKey] = '';
    expect(HeroTmdbSynopsis.permitted(local, 'es'), isFalse);
  });

  group('Featured hero synopsis fallback', () {
    const original = 'Original overview from the catalog.';
    const translation = 'Sinopsis traducida.';
    const local = Featured(title: 'Local', overview: original, meta: [],
      backdrop: '', reason: '', match: null);
    const remote = Featured(title: 'Remoto', overview: original, meta: [],
      backdrop: '', reason: '', match: null, anilistId: 1);
    late _Settings settings;

    setUp(() {
      settings = _Settings();
      JiruHubStorage.settings = settings;
      settings.entriesByKey.addAll({
        SettingKey.tmdbKey: '0' * 32,
        SettingKey.homeTmdbArtwork: false,
        SettingKey.homeOnlineDiscovery: true,
        SettingKey.homeMetadata: true,
      });
    });

    String display({Featured item = local, String? spanishSynopsis,
        Object? locale = 'es-MX', bool showPreviewActions = true}) =>
      featuredHeroOverview(item, locale: locale,
        showPreviewActions: showPreviewActions,
        spanishSynopsis: spanishSynopsis);

    test('shows original while loading or when translation is missing or blank', () {
      expect(display(), original);
      expect(display(spanishSynopsis: ''), original);
      expect(display(spanishSynopsis: '   '), original);
      expect(display(item: remote), original);
    });

    test('prefers a permitted Spanish translation even with artwork off', () {
      expect(display(spanishSynopsis: translation), translation);
      expect(display(item: remote, spanishSynopsis: translation), translation);
    });

    test('shows original without a valid TMDB credential', () {
      settings.entriesByKey.remove(SettingKey.tmdbKey);
      expect(display(), original);
      expect(display(spanishSynopsis: translation), original);
      settings.entriesByKey[SettingKey.tmdbKey] = 'invalid';
      expect(display(spanishSynopsis: translation), original);
    });

    test('shows original when the relevant online permission is disabled', () {
      settings.entriesByKey[SettingKey.homeMetadata] = false;
      expect(display(spanishSynopsis: translation), original);
      expect(display(item: remote, spanishSynopsis: translation), translation);
      settings.entriesByKey[SettingKey.homeOnlineDiscovery] = false;
      expect(display(item: remote, spanishSynopsis: translation), original);
    });

    test('shows original outside Spanish or when preview actions are hidden', () {
      expect(display(locale: 'en', spanishSynopsis: translation), original);
      expect(display(locale: null, spanishSynopsis: translation), original);
      expect(display(showPreviewActions: false, spanishSynopsis: translation), original);
    });
  });
}
