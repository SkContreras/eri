import 'package:jiruhub/edition.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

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
  late String url = widget.extensionRuntime.extension.webSite + widget.url;
  late final cookieManager = CookieManager.instance();
  late Uri loadUrl = Uri.parse(url);

  Future<void> _setCookie() async {
    if (loadUrl.host != Uri.parse(url).host) {
      return;
    }
    final cookies = await cookieManager.getCookies(url: WebUri.uri(loadUrl));
    final cookieString =
        cookies.map((e) => '${e.name}=${e.value}').toList().join(';');
    widget.extensionRuntime.setCookie(
      cookieString,
    );
  }

  @override
  void dispose() {
    if (!isTvEdition) _setCookie();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (isTvEdition) return const SizedBox.shrink();
    return Scaffold(
      appBar: AppBar(
        title: Text(loadUrl.toString()),
      ),
      body: InAppWebView(
        initialUrlRequest: URLRequest(
          url: WebUri(url),
        ),
        initialSettings: InAppWebViewSettings(
          userAgent: JiruHubStorage.getUASetting(),
        ),
        onLoadStart: (controller, url) {
          setState(() {
            loadUrl = url!;
          });
        },
      ),
    );
  }
}
