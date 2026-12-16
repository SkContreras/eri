/// Public viewing destinations supplied for a single release. Do not resolve
/// an arbitrary link from a description, a chat message or an extension.
class OfficialStream {
  const OfficialStream(this.site, this.url, this.icon, this.color);
  final String site;
  final Uri url;
  final String? icon;
  final int? color;

  static const _domains = {
    'Crunchyroll': ['crunchyroll.com'],
    'Netflix': ['netflix.com'],
    'Prime Video': [
      'primevideo.com',
      'amazon.com',
      'amazon.co.jp',
      'amazon.com.mx',
      'amazon.es',
      'amazon.co.uk',
      'amazon.de',
      'amazon.fr',
      'amazon.it',
      'amazon.ca',
    ],
    'Max': ['max.com', 'hbomax.com', 'hbo.com'],
    'Disney+': ['disneyplus.com'],
    'HIDIVE': ['hidive.com'],
    'Hulu': ['hulu.com', 'hulu.jp'],
    'Apple TV': ['tv.apple.com'],
    'YouTube': ['youtube.com', 'youtu.be'],
    'Bilibili': ['bilibili.tv', 'bilibili.com'],
    'Adult Swim': ['adultswim.com'],
    'Tubi': ['tubitv.com'],
    'Ani-One': ['ani-one.com'],
    'Anime Onegai': ['animeonegai.com'],
    'Anime Digital Network': [
      'animationdigitalnetwork.com',
      'animedigitalnetwork.fr',
    ],
    'iQIYI': ['iq.com', 'iqiyi.com'],
    'Jonu Play': ['jonuplay.com'],
    'Plex': ['watch.plex.tv'],
    'Pluto TV': ['pluto.tv'],
    'RetroCrush': ['retrocrush.tv'],
    'Rakuten Viki': ['viki.com'],
    'ABEMA': ['abema.tv'],
    'd Anime Store': ['animestore.docomo.ne.jp'],
    'U-NEXT': ['video.unext.jp'],
    'Bandai Channel': ['b-ch.com'],
    'AnimeBox': ['anime-box.com', 'animebox.es'],
    'Gundam Info': ['gundam.info'],
    'Paramount+': ['paramountplus.com'],
  };

  static List<OfficialStream> decode(Object? raw) {
    if (raw is! List<Object?>) return const [];
    final found = <String, OfficialStream>{};
    for (final row in raw.whereType<Map<Object?, Object?>>()) {
      final address = row['url'];
      if (row['type'] != 'STREAMING' ||
          address is! String ||
          address.length > 2048 ||
          address.contains(r'\')) {
        continue;
      }
      final uri = Uri.tryParse(address);
      if (uri == null ||
          !{'http', 'https'}.contains(uri.scheme) ||
          uri.userInfo.isNotEmpty ||
          uri.hasPort ||
          uri.path.length < 2 ||
          uri.pathSegments.any(
            (e) => const {
              'redirect',
              'login',
              'logout',
              'signin',
              'account',
              'out',
              'link',
            }.contains(e.toLowerCase()),
          )) {
        continue;
      }
      final platform = _domains.entries
          .where(
            (entry) => entry.value.any(
              (d) => uri.host == d || uri.host.endsWith('.$d'),
            ),
          )
          .firstOrNull
          ?.key;
      if (platform == null || found.containsKey(platform)) continue;
      // Some older public listings use HTTP. Never downgrade the browser.
      final url = uri.replace(scheme: 'https');
      final color = row['color'];
      final icon = row['icon'];
      final image =
          icon is String &&
              RegExp(
                r'^https://s\d+\.anilist\.co/file/anilistcdn/link/icon/[A-Za-z0-9_-]+\.png$',
              ).hasMatch(icon)
          ? icon
          : null;
      final tone =
          color is String && RegExp(r'^#[\da-fA-F]{6}$').hasMatch(color)
          ? int.tryParse('FF${color.substring(1)}', radix: 16)
          : null;
      found[platform] = OfficialStream(platform, url, image, tone);
    }
    final result = found.values.toList();
    final order = _domains.keys.toList();
    result.sort(
      (a, b) => order.indexOf(a.site).compareTo(order.indexOf(b.site)),
    );
    return List.unmodifiable(result);
  }
}
