import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/views/widgets/cover.dart';

class DetailMediaGallery extends StatelessWidget {
  const DetailMediaGallery({
    super.key,
    required this.title,
    required this.backdrops,
    required this.posters,
    required this.onTrailer,
    this.trailerBusy = false,
    this.imageHeaders = const {},
  });

  final String title;
  final List<String> backdrops, posters;
  final VoidCallback? onTrailer;
  final bool trailerBusy;
  /// Only source-owned URLs carry the source's public request headers.
  final Map<String, Map<String, String>> imageHeaders;

  void _showImage(BuildContext context, String url) {
    showDialog<void>(
      context: context,
      builder: (context) => Dialog.fullscreen(
        backgroundColor: Theme.of(context).colorScheme.surface,
        child: SafeArea(
          child: Stack(
            fit: StackFit.expand,
            children: [
              InteractiveViewer(
                maxScale: 5,
                child: Center(
                  child: Cover(
                    alt: title,
                    url: url,
                    headers: imageHeaders[url],
                    noText: true,
                    fit: BoxFit.contain,
                  ),
                ),
              ),
              Positioned(
                top: 12,
                right: 12,
                child: IconButton(
                  tooltip: 'common.close'.i18n,
                  color: Colors.white,
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _rail(
    BuildContext context,
    String heading,
    List<String> images, {
    required bool portrait,
  }) {
    final height = portrait ? 174.0 : 142.0;
    final width = portrait ? 116.0 : 252.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          heading,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: height,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: images.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (context, index) {
              final url = images[index];
              return SizedBox(
                width: width,
                child: Material(
                  type: MaterialType.transparency,
                  borderRadius: BorderRadius.circular(12),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Cover(
                        alt: title,
                        url: url,
                        headers: imageHeaders[url],
                        noText: true,
                        fit: BoxFit.cover,
                      ),
                      Semantics(
                        button: true,
                        label: '$heading ${index + 1}',
                        child: InkWell(onTap: () => _showImage(context, url)),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (backdrops.isEmpty && posters.isEmpty && onTrailer == null) {
      return const SizedBox.shrink();
    }
    final scheme = Theme.of(context).colorScheme;
    final trailer = onTrailer == null
        ? null
        : Material(
            color: scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            child: SizedBox(
              height: 196,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (backdrops.firstOrNull ?? posters.firstOrNull
                      case final image?)
                    Cover(
                      alt: title,
                      url: image,
                      headers: imageHeaders[image],
                      noText: true,
                      fit: BoxFit.cover,
                    ),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          scheme.surface.withValues(alpha: .08),
                          scheme.surface.withValues(alpha: .95),
                        ],
                      ),
                    ),
                  ),
                  InkWell(
                    onTap: trailerBusy ? null : onTrailer,
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Align(
                        alignment: Alignment.bottomLeft,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (trailerBusy)
                              const SizedBox.square(
                                dimension: 26,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            else
                              Icon(
                                Icons.play_circle_fill,
                                color: Theme.of(context).colorScheme.primary,
                                size: 34,
                              ),
                            const SizedBox(width: 10),
                            Flexible(
                              child: Text(
                                'detail.watch-trailer'.i18n,
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
    final behavior = ScrollConfiguration.of(context);
    final visuals = ScrollConfiguration(
      behavior: behavior.copyWith(
        dragDevices: {...behavior.dragDevices, PointerDeviceKind.mouse},
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (backdrops.isNotEmpty)
            _rail(context, 'detail.backdrops'.i18n, backdrops, portrait: false),
          if (backdrops.isNotEmpty && posters.isNotEmpty)
            const SizedBox(height: 17),
          if (posters.isNotEmpty)
            _rail(context, 'detail.posters'.i18n, posters, portrait: true),
        ],
      ),
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 28),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (trailer == null) return visuals;
          if (backdrops.isEmpty && posters.isEmpty) return trailer;
          return constraints.maxWidth >= 790
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: constraints.maxWidth * .36, child: trailer),
                    const SizedBox(width: 22),
                    Expanded(child: visuals),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [trailer, const SizedBox(height: 20), visuals],
                );
        },
      ),
    );
  }
}
