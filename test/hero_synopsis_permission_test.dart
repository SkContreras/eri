import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/providers/hero_tmdb_synopsis.dart';
import 'package:jiruhub/models/featured.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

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
}
