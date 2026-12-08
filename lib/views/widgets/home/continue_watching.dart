import 'dart:io';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/history.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/theme/sameeri_palette.dart';
import 'package:jiruhub/views/widgets/home/home_section_header.dart';
import 'package:jiruhub/views/widgets/home/home_recent.dart';

/// VideoController stores integer seconds; also accept legacy clock strings.
Duration? parseVideoProgress(String value) {
  final text = value.trim();
  if (text.isEmpty) return null;
  final seconds = int.tryParse(text);
  if (seconds != null) {
    return seconds < 0 ? null : Duration(seconds: seconds);
  }
  final parts = text.split(':').map(int.tryParse).toList();
  if (parts.length < 2 || parts.length > 3 || parts.any((v) => v == null || v < 0)) {
    return null;
  }
  if (parts.skip(1).any((v) => v! >= 60)) return null;
  return Duration(seconds: parts.fold<int>(0, (a, v) => a * 60 + v!));
}

class ContinueWatching extends StatelessWidget {
  const ContinueWatching({super.key, required this.histories, this.onRate});
  final List<History> histories;
  final ValueChanged<History>? onRate;

  @override
  Widget build(BuildContext context) {
    final items = histories.where((h) => h.type == ExtensionType.bangumi).toList()
      ..sort((a, b) => b.date.compareTo(a.date));
    final visible = items.take(3).toList();
    if (visible.isEmpty) return const SizedBox.shrink();
    final pc = Get.find<PaletteController>();
    return Obx(() {
      final p = pc.palette.value;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          HomeSectionHeader(label: 'TU SESIÓN', title: 'Continuar viendo',
            accent: p.accent, onMore: () => showDialog<void>(
              context: context,
              builder: (context) => Dialog(
                child: SizedBox(width: 850, height: 300,
                  child: Padding(padding: const EdgeInsets.all(20),
                    child: onRate == null ? HomeRecent(data: items) : ListView.separated(
                      itemCount: items.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 12),
                      itemBuilder: (context, index) => _ContinueCard(
                        history: items[index], palette: p, onRate: onRate,
                      ),
                    ))),
              ),
            )),
          const SizedBox(height: 14),
          LayoutBuilder(builder: (context, constraints) {
            if (constraints.maxWidth < 960 && visible.length > 1) {
              return Column(children: [
                for (var i = 0; i < visible.length; i++) ...[
                  if (i > 0) const SizedBox(height: 14),
                  _ContinueCard(history: visible[i], palette: p, onRate: onRate),
                ],
              ]);
            }
            return Row(children: [
              for (var i = 0; i < visible.length; i++) ...[
                if (i > 0) const SizedBox(width: 14),
                Expanded(child: _ContinueCard(history: visible[i], palette: p, onRate: onRate)),
              ],
            ]);
          }),
        ],
      );
    });
  }
}

class _ContinueCard extends StatelessWidget {
  const _ContinueCard({required this.history, required this.palette, this.onRate});
  final History history;
  final SameeriPalette palette;
  final ValueChanged<History>? onRate;

  ImageProvider? _image(String? path) {
    if (path == null || path.trim().isEmpty) return null;
    final uri = Uri.tryParse(path);
    if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
      return NetworkImage(path);
    }
    if (uri != null && uri.scheme == 'file') return FileImage(File.fromUri(uri));
    return FileImage(File(path));
  }

  Widget _placeholder() => const ColoredBox(
    color: Colors.black26,
    child: Center(child: Icon(Icons.movie_outlined, color: Colors.white38)),
  );

  @override
  Widget build(BuildContext context) {
    final h = history;
    final p = palette;
    final cur = parseVideoProgress(h.progress);
    final total = parseVideoProgress(h.totalProgress);
    final valid = cur != null && total != null && total.inSeconds > 0;
    final fraction = valid
        ? (cur!.inSeconds / total!.inSeconds).clamp(0.0, 1.0).toDouble()
        : 0.0;
    final remaining = valid
        ? (total!.inSeconds - cur!.inSeconds).clamp(0, total.inSeconds).toInt()
        : null;
    final img = _image(h.cover);
    final label = remaining == null ? 'Progreso no disponible'
        : remaining == 0 ? 'Completado'
        : remaining < 60 ? '< 1 min restante'
        : '${(remaining / 60).ceil()} min restantes';
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () => router.push(Uri(path: '/detail', queryParameters: {
          'url': h.url, 'package': h.package,
        }).toString()),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 700),
          height: 124 + (MediaQuery.textScalerOf(context).scale(16) - 16).clamp(0.0, 48.0).toDouble() * 4,
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: p.surface.withOpacity(.6),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: Color.lerp(p.accent, p.accentAlt, .5)!.withOpacity(.35)),
          ),
          child: LayoutBuilder(builder: (context, constraints) {
            final imageWidth = (constraints.maxWidth * .32).clamp(0.0, 142.0).toDouble();
            return Row(children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(width: imageWidth, height: double.infinity,
                  child: img == null ? _placeholder() : Image(
                    image: img, fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => _placeholder(),
                  )),
              ),
              const SizedBox(width: 8),
              Expanded(child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Expanded(child: Text(h.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800))),
                    if (onRate != null)
                      IconButton(
                        constraints: const BoxConstraints(minWidth: 36, minHeight: 32),
                        padding: EdgeInsets.zero,
                        iconSize: 20,
                        tooltip: 'Valorar anime',
                        onPressed: () => onRate!(h),
                        icon: const Icon(Icons.star_outline_rounded),
                      ),
                  ]),
                  const SizedBox(height: 4),
                  Text(h.episodeTitle, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, color: Colors.white60)),
                  const SizedBox(height: 14),
                  Row(children: [
                    Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, color: Colors.white70))),
                    if (valid) ...[
                      const SizedBox(width: 4),
                      Flexible(child: Text('${(fraction * 100).round()}%', maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, color: Colors.white70))),
                    ],
                  ]),
                  const SizedBox(height: 6),
                  Semantics(
                    label: 'Progreso de reproducción',
                    value: valid ? '${(fraction * 100).round()}%' : 'No disponible',
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: Stack(children: [
                        Container(height: 6, color: Colors.white.withOpacity(.14)),
                        FractionallySizedBox(widthFactor: fraction, child: Container(
                          height: 6, decoration: BoxDecoration(
                            gradient: LinearGradient(colors: [p.accent, p.accentSoft]),
                          ),
                        )),
                      ]),
                    ),
                  ),
                ],
              )),
            ]);
          }),
        ),
      ),
    );
  }
}
