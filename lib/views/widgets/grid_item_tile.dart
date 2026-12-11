import 'package:flutter/material.dart';
import 'package:jiruhub/views/widgets/cover.dart';
import 'package:jiruhub/views/widgets/media_poster.dart';
import 'package:jiruhub/views/widgets/platform_widget.dart';

class GridItemTile extends StatefulWidget {
  const GridItemTile({
    super.key,
    required this.title,
    this.cover,
    this.subtitle,
    this.onTap,
    this.headers,
    this.thumbnail = false,
  });
  final String title;
  final String? cover;
  final String? subtitle;
  final Function()? onTap;
  final Map<String, String>? headers;
  final bool thumbnail;

  @override
  State<GridItemTile> createState() => _GridItemTileState();
}

class _GridItemTileState extends State<GridItemTile> {
  bool _hovered = false, _focused = false;

  // Keep the classic grid caption outside the artwork. Only the image
  // uses Discover's bounded, DPR-aware provider, including on Android.
  Widget _artwork() => Cover(
    alt: widget.title,
    url: widget.cover,
    headers: widget.headers,
    thumbnail: true,
  );

  Widget _buildAndroid(BuildContext context) {
    return Stack(
      children: [
        Container(
          decoration: const BoxDecoration(
            borderRadius: BorderRadius.all(Radius.circular(8)),
          ),
          clipBehavior: Clip.antiAlias,
          child: _artwork(),
        ),
        Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              width: 350,
              height: 60,
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
              decoration: BoxDecoration(
                borderRadius: const BorderRadius.all(Radius.circular(8)),
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.transparent,
                    Colors.black.withOpacity(0.8),
                  ],
                ),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 8),
                  // 文字只显示一行
                  SizedBox(
                    height: 20,
                    child: Text(
                      widget.title,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                      ),
                    ),
                  ),
                  if (widget.subtitle != null)
                    Text(
                      widget.subtitle!,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10,
                      ),
                    ),
                ],
              ),
            )),
        Positioned.fill(
            child: Container(
          decoration: const BoxDecoration(
            borderRadius: BorderRadius.all(Radius.circular(8)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () {
                widget.onTap?.call();
              },
            ),
          ),
        )),
      ],
    );
  }

  Widget _buildDesktop(BuildContext context) {
    final active = _hovered || _focused;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero : const Duration(milliseconds: 150);
    final subtitle = widget.subtitle;
    const corners = BorderRadius.all(Radius.circular(13));
    return Tooltip(
      message: [widget.title, if (subtitle != null) subtitle].join('\n'),
      excludeFromSemantics: true,
      waitDuration: const Duration(milliseconds: 650),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: widget.onTap,
          onHover: (value) => setState(() => _hovered = value),
          onFocusChange: (value) => setState(() => _focused = value),
          borderRadius: corners,
          hoverColor: Colors.transparent,
          focusColor: Colors.transparent,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: corners,
                  child: AnimatedContainer(
                    duration: duration,
                    color: const Color(0xFF202239),
                    foregroundDecoration: BoxDecoration(
                      borderRadius: corners,
                      border: Border.all(
                        width: 1.5,
                        color: active ? Colors.white : Colors.white12,
                      ),
                    ),
                    child: AnimatedScale(
                      scale: active ? 1.035 : 1,
                      duration: duration,
                      curve: Curves.easeOutCubic,
                      child: _artwork(),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 15, height: 1.3, fontWeight: FontWeight.w600)),
              if (subtitle != null)
                Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: Colors.white70)),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Individual Discover sources use the same poster as the unified grid.
    if (widget.thumbnail) return MediaPoster(title:widget.title,
      subtitle:widget.subtitle ?? '', cover:widget.cover, headers:widget.headers,
      onTap:()=>widget.onTap?.call());
    return PlatformBuildWidget(
      androidBuilder: _buildAndroid,
      desktopBuilder: _buildDesktop,
    );
  }
}
