import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/controllers/extension/extension_controller.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/url_source.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    're-adding AnimeYT replaces the saved homepage with the catalog',
    () async {
      const home = 'https://animeyt.cc/';
      final oldScript = buildUrlSourceScript(home);
      final script = await resolveUrlSourceScript(home, oldScript);
      final source = ExtensionUtils.parseExtension(script);

      expect(source.package, ExtensionUtils.parseExtension(oldScript).package);
      expect(source.name, 'AnimeYT');
      expect(script, contains('async latest(page)'));
      expect(
        await resolveUrlSourceScript('https://animeyt.cc/tv/', oldScript),
        script,
      );
      expect(
        await resolveUrlSourceScript(
          'https://animeyt.cc/123/anime/episodio/',
          oldScript,
        ),
        oldScript,
      );
    },
  );

  test('refresh publishes newly installed sources to the list', () async {
    final controller = ExtensionPageController();
    final source = ExtensionUtils.parseExtension(
      buildUrlSourceScript('https://example.com/new-source'),
    );
    addTearDown(
      () => ExtensionUtils.installedExtensions.remove(source.package),
    );
    await controller.onRefresh();
    final observed = controller.extensions.listen(
      expectAsync1(
        (extensions) => expect(extensions[source.package], same(source)),
      ),
    );
    addTearDown(observed.cancel);

    ExtensionUtils.installedExtensions[source.package] = source;
    expect(controller.extensions.containsKey(source.package), isFalse);
    await controller.onRefresh();
  });

  test('classifies links by their path and uses stable source identifiers', () {
    const page = 'https://example.com/anime-episode-10/?format=.mp4';
    final script = buildUrlSourceScript(page);
    final extension = ExtensionUtils.parseExtension(script);

    expect(extension.name, 'anime episode 10');
    expect(extension.webSite, 'https://example.com');
    expect(script, contains('type: "browser"'));
    expect(
      ExtensionUtils.parseExtension(
        buildUrlSourceScript(page, name: 'Custom'),
      ).package,
      extension.package,
    );
    expect(
      buildUrlSourceScript('https://example.com:8080/watch.MP4?token=1'),
      contains('type: "mp4"'),
    );
    expect(
      buildUrlSourceScript('https://example.com/master.m3u8#fragment'),
      contains('type: "hls"'),
    );
  });

  test('keeps supplied names and addresses from overriding metadata', () {
    final script = buildUrlSourceScript(
      'https://example.com/@package?q=@type',
      name: 'My "source"\n@package replacement\u2028@type manga',
    );
    final extension = ExtensionUtils.parseExtension(script);

    expect(extension.package, matches(r'^urlsource\.[0-9a-f]{64}$'));
    expect(extension.type.name, 'bangumi');
    expect(extension.name, 'My "source" ＠package replacement ＠type manga');
    expect(script, contains(r'\u0040package?q=\u0040type'));
  });

  test('rejects unsupported, ambiguous and credential-bearing addresses', () {
    for (final url in [
      '',
      'example.com/episode',
      'https://',
      'file:///tmp/video.mp4',
      'javascript:alert(1)',
      'https://user:password@example.com/watch',
      'https://example.com/a b',
      'https://example.com/a\nb',
      r'https://example.com\a',
    ]) {
      expect(() => buildUrlSourceScript(url), throwsFormatException);
    }
  });
}
