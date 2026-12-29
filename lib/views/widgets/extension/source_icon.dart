import 'package:jiruhub/edition.dart';
import 'package:flutter/material.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/widgets/cache_network_image.dart';

class SourceIcon extends StatelessWidget {
  const SourceIcon(this.name, this.url, {
    super.key,
    required this.size,
    this.webSite,
    this.package,
    this.enabled = true,
  });

  final String name;
  final String? url;
  final double size;
  final String? webSite, package;

  static final _revision = ValueNotifier<int>(0);
  static bool local(String package) {
    try {
      return JiruHubStorage.settings.get('local-icon-$package') == true;
    } catch (_) { return false; }
  }

  static Future<void> setLocal(String package, bool value) async {
    await JiruHubStorage.settings.put('local-icon-$package', value);
    _revision.value++;
  }
  final bool enabled;

  // Local, source-specific symbols for missing favicons, unsupported image
  // formats, slow connections and disabled providers. No third-party proxy.
  (IconData, Color)? get _symbol {
    switch (name.trim().toLowerCase()) {
      case 'ramen para dos':
        return (Icons.ramen_dining_rounded, const Color(0xffb94526));
      case 'anmo sugoi':
        return (Icons.auto_awesome_rounded, const Color(0xffa53170));
      case 'areajugones':
        return (Icons.sports_esports_rounded, const Color(0xff086e78));
    }
    if (isStoreEdition) return null;
    final host = Uri.tryParse(webSite ?? '')?.host.replaceFirst(RegExp(r'^www\.'), '');
    final key = (host == null || host.isEmpty) ? name.trim().toLowerCase() : host;
    return switch (key) {
      'animefenix' || 'animefenix.vip' || 'ww1.animefenix.vip' =>
        (Icons.local_fire_department_rounded, const Color(0xffdc4815)),
      'jkanime' || 'jkanime.net' => (Icons.bolt_rounded, const Color(0xff593ab9)),
      'cuevana 3' || 'cuevana3n.pro' => (Icons.movie_rounded, const Color(0xff1464b7)),
      'animeyt' || 'animeyt.cc' => (Icons.smart_display_rounded, const Color(0xffcf204a)),
      'animeflv' || 'animeflv.at' => (Icons.play_circle_rounded, const Color(0xffe3750e)),
      'tiohentai' || 'tiohentai.com' => (Icons.visibility_off_rounded, const Color(0xff495265)),
      'animex' || 'animex.one' => (Icons.interests_rounded, const Color(0xff23344c)),
      'mangadex' || 'mangadex.org' || 'api.mangadex.org' => (Icons.menu_book_rounded, const Color(0xffd35320)),
      'tioanime' || 'tioanime.com' => (Icons.live_tv_rounded, const Color(0xff99710d)),
      'animeav1' || 'animeav1.com' => (Icons.change_history_rounded, const Color(0xff008574)),
      'katanime' || 'katanime.net' => (Icons.auto_awesome_rounded, const Color(0xff24608d)),
      'hentaila' || 'hentaila.com' => (Icons.lock_rounded, const Color(0xffc53f80)),
      'jiruhub latino' || '1024terabox.com' => (Icons.video_library_rounded, const Color(0xff926124)),
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final label = name.trim();
    final symbol = _symbol;
    final badge = DecoratedBox(
      decoration: BoxDecoration(
        color: symbol?.$2 ?? Colors.indigo.shade700,
        borderRadius: BorderRadius.circular(size / 5),
      ),
      child: Center(
        child: symbol != null
            ? Icon(symbol.$1, size: size * .68, color: Colors.white)
            : Text(
                label.isEmpty ? '?' : label.characters.first.toUpperCase(),
                style: TextStyle(color: Colors.white, fontSize: size * .52),
              ),
      ),
    );
    final uri = Uri.tryParse(url?.trim() ?? '');
    final remote = enabled && uri != null && uri.host.isNotEmpty &&
        uri.userInfo.isEmpty &&
        (uri.scheme == 'https' || uri.scheme == 'http');
    return SizedBox.square(
      dimension: size,
      child: !remote ? badge : ValueListenableBuilder<int>(
        valueListenable: _revision,
        builder: (_, _, _) => package != null && local(package!)
            ? badge
            : CacheNetWorkImagePic(uri.toString(), fit: BoxFit.contain,
                fallback: badge, placeholder: badge),
      ),
    );
  }
}
