import 'dart:io';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/models/favorite.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/theme/sameeri_palette.dart';
import 'package:jiruhub/views/widgets/home/home_section_header.dart';

class MyLibrary extends StatelessWidget {
  const MyLibrary({super.key, required this.favorites});
  final List<Favorite> favorites;

  @override
  Widget build(BuildContext context) {
    final items = List<Favorite>.of(favorites)
      ..sort((a, b) => b.date.compareTo(a.date));
    final pc = Get.find<PaletteController>();
    return Obx(() {
      final p = pc.palette.value;
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        HomeSectionHeader(label: 'GUARDADO PARA DESPUÉS', title: 'Mi biblioteca',
          accent: p.accent, onMore: () => router.push('/favorites')),
        const SizedBox(height: 14),
        if (items.isEmpty)
          const Padding(padding: EdgeInsets.symmetric(vertical: 16),
            child: Text('Aún no tienes títulos guardados.',
              style: TextStyle(color: Colors.white60)))
        else
          SizedBox(
            height: 292 + (MediaQuery.textScalerOf(context).scale(14) - 14).clamp(0.0, 42.0).toDouble() * 2,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(8, 12, 8, 8),
              itemCount: items.length,
              separatorBuilder: (_, __) => const SizedBox(width: 22),
              itemBuilder: (_, i) => _Poster(item: items[i], palette: p),
            ),
          ),
      ]);
    });
  }
}

class _Poster extends StatelessWidget {
  const _Poster({required this.item, required this.palette});
  final Favorite item;
  final SameeriPalette palette;

  Widget _placeholder() => ColoredBox(color: palette.surface,
    child: const Center(child: Icon(Icons.movie_outlined, color: Colors.white38)));

  Widget _image() {
    final cover = item.cover;
    if (cover == null || cover.trim().isEmpty) return _placeholder();
    final uri = Uri.tryParse(cover);
    final ImageProvider provider;
    if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http')) {
      provider = NetworkImage(cover);
    } else if (uri != null && uri.scheme == 'file') {
      provider = FileImage(File.fromUri(uri));
    } else {
      provider = FileImage(File(cover));
    }
    return Image(image: provider, fit: BoxFit.cover,
      errorBuilder: (_, __, ___) => _placeholder());
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 132,
    child: Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => router.push(Uri(path: '/detail', queryParameters: {
          'url': item.url, 'package': item.package,
        }).toString()),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 700),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white.withOpacity(.14)),
              boxShadow: [BoxShadow(color: palette.accent.withOpacity(.18), blurRadius: 18)],
            ),
            child: ClipRRect(borderRadius: BorderRadius.circular(13),
              child: AspectRatio(aspectRatio: .72, child: _image())),
          ),
          const SizedBox(height: 2),
          IgnorePointer(child: ExcludeSemantics(child: ClipRect(
            child: Align(alignment: Alignment.topCenter, heightFactor: .28,
              child: ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (r) => LinearGradient(
                  begin: Alignment.topCenter, end: Alignment.bottomCenter,
                  colors: [Colors.white.withOpacity(.35), Colors.transparent, Colors.transparent],
                  stops: const [0, .28, 1],
                ).createShader(r),
                child: Transform.flip(flipY: true,
                  child: ClipRRect(borderRadius: BorderRadius.circular(13),
                    child: AspectRatio(aspectRatio: .72, child: _image()))),
              ),
            ),
          ))),
          const SizedBox(height: 4),
          Tooltip(message: item.title, child: Text(item.title,
            maxLines: 1, overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700))),
        ]),
      ),
    ),
  );
}
