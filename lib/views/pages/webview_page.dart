import 'dart:async';
import 'dart:io' show Cookie;

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart' hide Cookie;
import 'package:jiruhub/data/services/episode_playback_options.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/log.dart';
import 'package:jiruhub/edition.dart';

/// Android sources can return a relative path or an absolute detail URL.
Uri? extensionWebPage(String site, String detail) {
  if (!EpisodePlaybackOptions.web(site) ||
      RegExp(r'[\x00-\x1f\\]').hasMatch(detail)) {
    return null;
  }
  final link = Uri.tryParse(detail);
  if (link == null || (link.hasScheme && !link.hasAuthority)) return null;
  final page = Uri.parse(site).resolveUri(link);
  return EpisodePlaybackOptions.web(page.toString()) ? page : null;
}

/// The platform can finish reading after both the page and the extension
/// have been removed. Keep the state object out of the asynchronous operation.
Future<void> syncExtensionCookies(
  ExtensionService source,
  Uri? page,
  Future<List<Cookie>> Function(String) read,
) async {
  if (page == null || !source.isAvailable) return;
  try {
    final site = source.extension.webSite;
    if (!EpisodePlaybackOptions.web(site) ||
        !EpisodePlaybackOptions.web(page.toString()) ||
        page.origin != Uri.parse(site).origin) {
      return;
    }

    final cookies = await read(page.toString());
    if (cookies.isEmpty ||
        !source.isAvailable ||
        site != source.extension.webSite) {
      return;
    }
    // Keep the host-only scope of the previous Android import, even when
    // a platform also supplies cookies scoped to a parent domain.
    final local = <Cookie>[];
    for (final cookie in cookies) {
      final raw = cookie.domain?.toLowerCase() ?? '';
      final domain = raw.startsWith('.') ? raw.substring(1) : raw;
      if (domain.isNotEmpty &&
          page.host != domain &&
          !page.host.endsWith('.$domain')) {
        continue;
      }
      cookie.domain = null;
      local.add(cookie);
    }
    if (local.isNotEmpty) await source.setCookies(local);
  } catch (error) {
    logger.warning('Could not sync web cookies (${error.runtimeType})');
  }
}

class WebViewPage extends StatefulWidget {
  const WebViewPage({
    super.key,
    required this.extensionRuntime,
    required this.url,
  });
  final ExtensionService extensionRuntime;
  final String url;

  @override
  State<WebViewPage> createState() => _WebViewPageState();
}

class _WebViewPageState extends State<WebViewPage> {
  late final Uri? initialPage = extensionWebPage(
    widget.extensionRuntime.extension.webSite,
    widget.url,
  );
  late Uri? loadUrl = initialPage;

  @override
  void dispose() {
    if (!isTvEdition) unawaited(
      syncExtensionCookies(
        widget.extensionRuntime,
        loadUrl,
        (url) async {
          final rows = await CookieManager.instance().getCookies(url: WebUri(url));
          return [for (final row in rows)
            Cookie(row.name, row.value.toString())..domain = row.domain];
        },
      ),
    );
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (isTvEdition) return const SizedBox.shrink();
    final page = initialPage;
    return Scaffold(
      appBar: AppBar(title: Text(loadUrl?.toString() ?? '')),
      body: page == null
          ? Center(child: Text('extension.add-source.invalid-url'.i18n))
          : InAppWebView(
              initialUrlRequest: URLRequest(url: WebUri(page.toString())),
              initialSettings: InAppWebViewSettings(
                userAgent: JiruHubStorage.getUASetting(),
              ),
              onLoadStart: (controller, url) {
                if (!mounted || loadUrl == url) return;
                setState(() => loadUrl = url);
              },
            ),
    );
  }
}
