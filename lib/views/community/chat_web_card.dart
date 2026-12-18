import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/services/community/chat_web_link.dart';
import 'package:jiruhub/services/external_browser_service.dart';

class ChatWebCard extends StatefulWidget {
  const ChatWebCard({
    super.key,
    required this.link,
    required this.es,
    this.service = const ChatPreviewService(),
    this.open = ExternalBrowserService.open,
  });
  final ChatWebLink link;
  final bool es;
  final ChatPreviewService service;
  final Future<bool> Function(Uri) open;

  @override
  State<ChatWebCard> createState() => _ChatWebCardState();
}

class _ChatWebCardState extends State<ChatWebCard> {
  DiscoverCancellation? _request;
  ChatLinkPreview? _preview;
  bool _opening = false, _openFailed = false;
  String t(String es, String en) => widget.es ? es : en;

  void _reset() {
    _request?.cancel();
    _request = null;
    _preview?.thumbnail?.dispose();
    _preview = null;
    _opening = _openFailed = false;
  }

  @override
  void didUpdateWidget(ChatWebCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.link.uri != widget.link.uri) _reset();
  }

  @override
  void dispose() {
    _reset();
    super.dispose();
  }

  Future<void> _load() async {
    if (_request != null) return;
    final request = DiscoverCancellation();
    setState(() => _request = request);
    try {
      final result = await widget.service.load(widget.link, request);
      if (request.cancelled) {
        result.thumbnail?.dispose();
        return;
      }
      _preview = result;
    } on DiscoverCancelled {
      return;
    } finally {
      if (mounted && identical(request, _request)) {
        setState(() => _request = null);
      }
    }
  }

  Future<void> _copy() async {
    final uri = widget.link.uri;
    String notice;
    try {
      await Clipboard.setData(ClipboardData(text: uri.toString()));
      notice = t('Enlace copiado', 'Link copied');
    } on PlatformException {
      notice = t('No se pudo copiar el enlace', 'Unable to copy link');
    }
    if (!mounted || uri != widget.link.uri) return;
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(notice)));
  }

  Future<void> _open() async {
    if (_opening) return;
    final uri = widget.link.uri;
    setState(() => _opening = true);
    final success = await widget.open(uri);
    if (!mounted || uri != widget.link.uri) return;
    setState(() {
      _opening = false;
      _openFailed = !success;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final uri = widget.link.uri;
    final title = _preview?.title;
    final thumbnail = _preview?.thumbnail;
    final loaded = title != null || thumbnail != null;
    final busy = _request != null;
    final hint = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    return Container(
      constraints: const BoxConstraints(maxWidth: 352),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors.outlineVariant),
      ),
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.language_rounded, size: 18, color: colors.primary),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  uri.host,
                  textDirection: TextDirection.ltr,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: colors.primary,
                  ),
                ),
              ),
              IconButton(
                tooltip: t('Copiar enlace', 'Copy link'),
                onPressed: _copy,
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.copy_rounded, size: 17),
              ),
            ],
          ),
          const SizedBox(height: 4),
          if (thumbnail != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(9),
                child: RawImage(
                  image: thumbnail,
                  fit: BoxFit.cover,
                  width: double.infinity,
                  height: 132,
                ),
              ),
            ),
          if (title != null)
            Text(
              title,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall,
            ),
          SelectableText(
            uri.toString(),
            textDirection: TextDirection.ltr,
            style: hint,
          ),
          if (!loaded) ...[
            const SizedBox(height: 6),
            if (busy)
              LinearProgressIndicator(
                semanticsLabel: t('Cargando vista previa', 'Loading preview'),
              )
            else
              Text(
                _preview == null
                    ? t(
                        'Al pedir la vista previa, el sitio y su servidor de imágenes verán tu IP.',
                        'A preview shares your IP with the site and its image host.',
                      )
                    : t('Vista previa no disponible.', 'Preview unavailable.'),
                style: hint,
              ),
          ],
          if (_openFailed)
            Text(
              t(
                'No se pudo abrir el navegador. Puedes copiar el enlace.',
                'Could not open the browser. You can copy the link.',
              ),
              style: hint?.copyWith(color: colors.error),
            ),
          Wrap(
            spacing: 4,
            children: [
              if (!loaded)
                TextButton(
                  onPressed: busy ? null : _load,
                  child: Text(
                    _preview == null
                        ? t('Vista previa', 'Preview')
                        : t('Reintentar', 'Retry'),
                  ),
                ),
              TextButton.icon(
                onPressed: _opening ? null : _open,
                icon: const Icon(Icons.open_in_new_rounded, size: 16),
                label: Text(t('Abrir en el navegador', 'Open in browser')),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
