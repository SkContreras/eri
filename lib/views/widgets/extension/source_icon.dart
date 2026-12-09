import 'package:flutter/material.dart';
import 'package:jiruhub/views/widgets/cache_network_image.dart';

class SourceIcon extends StatelessWidget {
  const SourceIcon(this.name, this.url, {super.key, required this.size});

  final String name;
  final String? url;
  final double size;

  @override
  Widget build(BuildContext context) {
    final label = name.trim();
    final badge = DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.indigo.shade700,
        borderRadius: BorderRadius.circular(size / 5),
      ),
      child: Center(
        child: Text(
          label.isEmpty ? '?' : label.characters.first.toUpperCase(),
          style: TextStyle(color: Colors.white, fontSize: size * .52),
        ),
      ),
    );
    final uri = Uri.tryParse(url?.trim() ?? '');
    final remote = uri != null && uri.host.isNotEmpty &&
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
