import 'package:jiruhub/edition.dart';
import 'package:jiruhub/utils/url_reader.dart';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/url_source.dart' show buildUrlSourceScript;

/// Use the new bundled reader in memory, without writing to the profile.
/// Only known, unedited releases are eligible. A version string is insufficient.
const _previous = <String, Set<String>>{
  'animed23.com': {
    '592d77c23d4674dac3f6beb419b0b6399b59e5780da9a68c15953579fe0a6a52', // v0.1.2
  },
  'kotomare.com': {
    'c71e13294f844c58e6679658f1fc8499b771cd62e2a8eaaff4962fc04a27dc22', // v1.0.1
  },
  'animeav1.com': {
    'ff36e4e365208049cbc382474669e1ff27a63aba561dfc1a8bb952f10b3d3b95', // v0.1.2
    '2ef4a719c1bf78da47bc87fdba7f5ff93575701d2d26f56883f26403fd133ccf', // v0.1.0
  },
  'animefenix.vip': {
    '313c4fbafef310936807d262a0ed52a58b0ff2c7600285c49b039a61375e4c05', // v0.2.1
  },
  'animex.one': {
    'dbaaef24da4de273172609aef6d1605c3f03cd5360f9bcbe00281ca927d45f69', // v0.1.0
  },
  'animeyt.cc': {
    '7e0a8d637a7ee3a79841290324805cf2b12c40cf22c25f3868193bbeca7e084e', // v0.2.0
  },
  'jiruhublatino': {
    '308048223f900d051a8611ea554e079a01977a4aea1b1dd07008732caa3d2585', // v0.3.7
    'd4d1135c77b7839cdbe32316b0362cff673739ff1b42b025eafcf89ce1b1b78d', // v0.3.6
    '94ea047c9b74e83e893c18afed84732d200de21361da6f321931b1723399e0ce', // v0.3.5
  },
  'jkanime.net': {
    '6270292584be6641add340dae5542f148a3da8cdc72a93b37daaeec684ad2955', // v0.2.5
    '984ae95f34534049558293cab85c6fc54c0356e18d9c86e2131bc19da14eeb8f', // v0.2.3
    '32b8e4e243aa039ca3ddf21c6a12c6d371800e6a1d7ed4d763b95bc322ed8cff', // v0.2.2
  },
  'mangadex.org': {
    'cd0dbbcbc3a81ce7358e67110194f0c2d9e3353f705e65d81505f9c04ae52b2d', // v0.0.5
    '37db118ae07dc2a57265a323c80555f90d3065f579550e4df43074960cf902bb', // v0.0.5
    '5802cb93e4f08e5401955d24bf1f382338e4cfd84d6cc402d61edc0f7425708f', // v0.0.4
    '71bd689ae30d9bfea47b915f607bbc9f92dcc80f4dbe1d684a8199b4dd892876', // v0.0.3
  },
  'tioanime': {
    'ef5c6467d7b11c29be55bc22c86cc8c8c433a906f157214061e590fc266023d6', // v0.2.6
    'b723523035d8ece19ece1b37a410058add81d2ab5d8385d2c7b8f1b0d0626184', // v0.2.3
    '543660c15abc4f0f4ebd70d1df33d94de0d29b0599f8a49313a0f2668e413480', // v0.2.2
    '99b4942f45d8cea9fd7102faaaf6b8263d1c397d00b38f37f197b7506265ab1d', // v0.2.1
  },
  'tiohentai': {
    'fd283b36559c80b599595d163f24a8cbb7d0f9e03fef7996d4c78560c211a2d8', // v0.2.1
  },
};

String _digest(String source) => sha256.convert(utf8.encode(source)).toString();

const _oldTemplates = {
  '9271472623b82bc24c4cf481fb76efeb0bf95146a3cb4ef3e2c79875231afb94', // Desktop 0.1.18
  '94518a277795d7b6c43be2ed670909e68a8e5053d6e672104c6061b853c90e7e',
  '1927b57bc93194bd3e784a94bef3be96612da215d80a93985d570d20f58554f7',
  'd6df1a78023ee4631a453b75a1b582b169c8dffd32f91424db1d6c98db0ddb7e',
  'af0dd73a084e50e19856990b50060f004cb9691be8d6b0ea3bfb2247173a1c6f',
  '30fb7700e4857395c56dca0271abc6a83e66adb7f08038029d112b9e09ce84df',
};

const _storeTemplate018 = '99bd1c0a4bb099af2aff3be4581ec269744b9b5081bf2525d079bf44beb2fde2';

const _declarations = 'const sourceUrl = __ERI_SOURCE_URL__;\n'
    'const sourceName = __ERI_SOURCE_NAME__;';

String _render(String template, String url, String name) =>
    template.replaceAllMapped(RegExp(r'__ERI_SOURCE_(URL|NAME)__'),
        (match) => match[1] == 'URL' ? url : name);

Future<String> _bundled(String id, Extension ext) async {
  final source = await rootBundle.loadString('extensions/$id.js');
  if (ext.package == id) return source;
  // Imported copies retain their own history, name, preferences and switch.
  return source
      .replaceFirst(RegExp(r'^// @package[ \t]+[^\r\n]+', multiLine: true),
          '// @package ${ext.package}')
      .replaceFirst(RegExp(r'^// @name[ \t]+[^\r\n]+', multiLine: true),
          '// @name ${ext.name}');
}

Future<String> installedExtensionScript(Extension ext, String original) async {
  final package = ext.package;
  final script = original.replaceAll('\r\n', '\n');
  if (isStoreEdition) {
    if (!package.startsWith('urlsource.')) return original;
    return _upgradeReader(ext, script, original);
  }
  final hashes = _previous[package];
  if (hashes != null && hashes.contains(_digest(script))) {
    return _bundled(package, ext);
  }
  if (!package.startsWith('urlsource.')) return original;
  if (package == 'urlsource.${_digest("https://animeyt.cc/")}') {
    final canonical = script.replaceFirst(
        '// @package $package', '// @package      animeyt.cc');
    if (_previous['animeyt.cc']!.contains(_digest(canonical))) {
      return _bundled('animeyt.cc', ext);
    }
  }
  // The oldest importer saved only the homepage as "episode 1". Do not
  // convert saved individual pages, direct media links or handwritten files.
  final origin = Uri.tryParse(ext.webSite);
  const known = {'animeflv.at', 'cuevana3n.pro', 'tiohentai.com', 'animeyt.cc'};
  if (origin != null && origin.scheme == 'https' && !origin.hasPort &&
      origin.userInfo.isEmpty && known.contains(origin.host)) {
    final host = origin.host;
    for (final home in ['https://$host/', 'https://$host']) {
      if (package != 'urlsource.${_digest(home)}') continue;
      final legacy = buildUrlSourceScript(home, name: ext.name);
      if (legacy != script) break;
      if (host == 'animeyt.cc') return _bundled('animeyt.cc', ext);
      if (host == 'tiohentai.com') return _bundled('tiohentai', ext);
      final header = legacy.substring(0, legacy.indexOf('const title = '));
      return header + _render(await loadUrlReader(),
          jsonEncode('https://$host/'), jsonEncode(ext.name));
    }
  }
  return _upgradeReader(ext, script, original);
}

Future<String> _upgradeReader(Extension ext, String script, String original) async {
  final package = ext.package;
  final header = RegExp(r'^const sourceUrl = (".*");\nconst sourceName = (".*");',
      multiLine: true).firstMatch(script);
  if (header == null) return original;
  final digest = _digest(_declarations + script.substring(header.end));
  if (isStoreEdition ? digest != _storeTemplate018 : !_oldTemplates.contains(digest)) return original;
  if (!isStoreEdition && ext.webSite == 'https://tiohentai.com' &&
      header[1] == '"https://tiohentai.com/"' &&
      package == 'urlsource.${_digest("https://tiohentai.com/")}') {
    final home = buildUrlSourceScript('https://tiohentai.com/', name: ext.name);
    if (script.substring(0, header.start) == home.substring(0, home.indexOf('const title = '))) {
      return _bundled('tiohentai', ext);
    }
  }
  return script.substring(0, header.start) + _render(
      await loadUrlReader(), header[1]!, header[2]!);
}

/// This optional older reader was distributed outside the bundled set. Keep
/// its catalogue and settings. Only fill in missing details on its own origin.
Future<String> cuevanaDetailFallback(Extension ext) async {
  if (ext.name != 'Cuevana 3' || ext.version != 'v0.1.0' ||
      ext.author != 'サメeri' || ext.type != ExtensionType.bangumi ||
      !const {'https://cuevana3n.pro', 'https://cuevana3n.pro/'}.contains(ext.webSite)) {
    return '';
  }
  final adapter = _render(await loadUrlReader(),
      '"https://cuevana3n.pro/"', '"Cuevana 3"').replaceFirst(
          'export default class extends Extension', 'class PublicReader extends Extension');
  return r'''
    $adapter
    const reader = new PublicReader();
    const detail = original.detail.bind(original);
    const watch = original.watch.bind(original);
    original.detail = async function (raw) {
      const url = navigationUrl(raw, sourceUrl);
      if (!url || !/^\/(?:pelicula|serie)\//.test(absoluteUrl(url).path)) return detail(raw);
      let result, failure;
      try {
        result = await detail(raw);
        if (result?.title && result.episodes?.some(group => group.urls?.length)) return result;
      } catch (error) { failure = error; }
      try {
        const fallback = await reader.detail(url);
        if (fallback.episodes.length || !result?.title) return fallback;
      } catch (error) {
        if (!result?.title) throw failure || error;
      }
      return result;
    };
    original.watch = async function (raw) {
      const url = navigationUrl(raw, sourceUrl);
      if (url && reader._episodePages.has(url)) return reader.watch(url);
      // A restored episode can outlive the reader's in-memory page list.
      if (!url || !/^\/(?:pelicula\/[^/]+|serie\/[^/]+\/episodio-\d+x\d+)\/?$/.test(absoluteUrl(url).path)) {
        return watch(raw);
      }
      let result, failure;
      try {
        result = await watch(raw);
        if (result?.url && !result.url.startsWith('error://')) return result;
      } catch (error) { failure = error; }
      try { return await reader.watch(url); } catch (error) {
        if (result) return result;
        throw failure || error;
      }
    };
  '''.replaceFirst(r'$adapter', adapter);
}
