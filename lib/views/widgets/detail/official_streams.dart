import 'dart:async';
import 'package:flutter/material.dart';
import 'package:jiruhub/models/official_stream.dart';
import 'package:jiruhub/services/external_browser_service.dart';

class OfficialStreams extends StatelessWidget {
  const OfficialStreams({
    super.key,
    required this.links,
    this.open = ExternalBrowserService.open,
  });
  final List<OfficialStream> links;
  final Future<bool> Function(Uri) open;

  @override
  Widget build(BuildContext context) {
    if (links.isEmpty) return const SizedBox.shrink();
    final es = Localizations.localeOf(context).languageCode == 'es';
    Future<void> visit(OfficialStream link) async {
      if (await open(link.url) || !context.mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            es
                ? 'No se pudo abrir el navegador.'
                : 'Could not open the browser.',
          ),
        ),
      );
    }

    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 6,
      runSpacing: 6,
      children: [
        Padding(
          padding: const EdgeInsets.only(right: 4),
          child: Text(
            es ? 'Ver en sitios oficiales' : 'Watch on official sites',
            style: const TextStyle(
              color: Color(0xFFCED5E4),
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        for (final link in links)
          Tooltip(
            message: link.site,
            child: Semantics(
              button: true,
              label: link.site,
              child: Material(
                color: link.color == null
                    ? const Color(0xFF304157)
                    : Color.alphaBlend(
                        const Color(0x44000000),
                        Color(link.color!),
                      ),
                borderRadius: BorderRadius.circular(10),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => unawaited(visit(link)),
                  child: SizedBox.square(
                    dimension: 32,
                    child: Center(
                      child: link.icon == null
                          ? _initials(link)
                          : Image.network(
                              link.icon!,
                              width: 19,
                              height: 19,
                              cacheWidth: 48,
                              excludeFromSemantics: true,
                              errorBuilder: (_, _, _) => _initials(link),
                            ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _initials(OfficialStream link) => ExcludeSemantics(
    child: Text(
      link.site[0],
      style: const TextStyle(
        color: Colors.white,
        fontSize: 16,
        fontWeight: FontWeight.w900,
      ),
    ),
  );
}
