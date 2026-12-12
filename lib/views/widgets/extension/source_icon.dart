import 'package:flutter/material.dart';
import 'package:jiruhub/views/widgets/cache_network_image.dart';

class SourceIcon extends StatelessWidget {
  const SourceIcon(this.name, this.url, {
    super.key,
    required this.size,
    this.webSite,
    this.enabled = true,
  });

  final String name;
  final String? url;
  final double size;
  final String? webSite;
  final bool enabled;

  // Local, source-specific symbols for missing favicons, unsupported image
  // formats, slow connections and disabled providers. No third-party proxy.
  (IconData, Color)? get _symbol {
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
      'mangadex' || 'api.mangadex.org' => (Icons.menu_book_rounded, const Color(0xffd35320)),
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
      child: remote
          ? CacheNetWorkImagePic(uri.toString(), fit: BoxFit.contain,
              fallback: badge, placeholder: badge)
          : badge,
    );
  }
}
