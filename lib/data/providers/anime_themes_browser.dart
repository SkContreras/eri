import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:jiruhub/data/providers/anime_themes_provider.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:path/path.dart' as p;

enum ThemesFailure implements Exception {
  unavailable,
  service,
  cancelled,
  timeout,
  rateLimit,
  session,
  storage,
}

/// The browser may hide Retry-After on cross-origin responses.
class ThemesBrowserRateLimit implements Exception {
  const ThemesBrowserRateLimit(this.retryAfter);
  final String? retryAfter;
}

/// All operations in one sync use the same first-party browsing context.
/// The only local marker is not a credential. WebView2 owns the cookies.
abstract interface class AnimeThemesBrowser {
  static const marker = 'webview2:local';
  static const site = 'https://animethemes.moe';
  static String entryPage({required bool interactive}) =>
      interactive ? '$site/profile' : '$site/';
  static bool accepts(Uri? url) =>
      url != null &&
      url.scheme == 'https' &&
      url.host == 'animethemes.moe' &&
      url.port == 443 &&
      url.userInfo.isEmpty;

  Future<void> open({required bool interactive, required CancelToken cancel});
  Future<Map<Object?, Object?>> request(
    String query,
    Map<String, Object?> variables,
  );
  Future<void> close({required bool forget});
}

class ThemesWindowsBrowser implements AnimeThemesBrowser {
  ThemesWindowsBrowser({this.profile});
  final String? profile;
  static const _channel = MethodChannel('sameeri/themes_browser');
  WebViewEnvironment? _environment;
  _ThemesWindow? _window;

  Future<WebViewEnvironment> _create() async {
    await _channel.invokeMethod<void>('initialize');
    final folder = Directory(
      p.join(
        profile ?? JiruHubDirectory.getCacheDirectory,
        'AnimeThemes.WebView2',
      ),
    );
    await folder.create(recursive: true);
    return WebViewEnvironment.create(
      settings: WebViewEnvironmentSettings(userDataFolder: folder.path),
    );
  }

  @override
  Future<void> open({
    required bool interactive,
    required CancelToken cancel,
  }) async {
    final environment = _environment = await _create();
    if (cancel.isCancelled) throw ThemesFailure.cancelled;
    final window = _window = _ThemesWindow(webViewEnvironment: environment);
    await window.openUrlRequest(
      urlRequest: URLRequest(
        url: WebUri(AnimeThemesBrowser.entryPage(interactive: interactive)),
      ),
      settings: InAppBrowserClassSettings(
        browserSettings: InAppBrowserSettings(
          toolbarTopFixedTitle: 'AnimeThemes · animethemes.moe',
          hidden: !interactive,
        ),
        webViewSettings: InAppWebViewSettings(
          useShouldOverrideUrlLoading: true,
          javaScriptCanOpenWindowsAutomatically: false,
          isInspectable: false,
        ),
      ),
    );
    final loaded =
        await Future.any([
          window.loaded.future,
          cancel.whenCancel.then((_) => ThemesFailure.cancelled),
        ]).timeout(
          const Duration(seconds: 30),
          onTimeout: () => ThemesFailure.timeout,
        );
    if (loaded != null) throw loaded;
    if (interactive && !cancel.isCancelled && !window.closed) {
      await _openLoginDialog(window);
    }
  }

  // The official profile uses a client-rendered dialog. Only press its
  // launcher, once. Never submit a form or reopen a dismissed dialog.
  static Future<void> _openLoginDialog(_ThemesWindow window) async {
    try {
      await window.webViewController
          ?.callAsyncJavaScript(
            functionBody:
                '''
        const deadline = Date.now() + 8000;
        function launch() {
          if (window !== window.top || location.origin !== '${AnimeThemesBrowser.site}' ||
              !['/profile', '/profile/'].includes(location.pathname) ||
              document.querySelector('[role="dialog"]') || Date.now() >= deadline) return;
          const button = Array.from(document.querySelectorAll('button[aria-haspopup="dialog"]'))
            .find(b => !b.disabled && !b.form && b.getClientRects().length &&
              b.textContent.trim().toLowerCase() === 'login');
          if (button) {
            button.click();
            return;
          }
          setTimeout(launch, 180);
        }
        launch();
      ''',
          )
          .timeout(const Duration(seconds: 2));
    } catch (_) {
      // Manual Login on the profile remains available if the DOM changes.
    }
  }

  // No script reads forms, page storage or cookies. Only the official page
  // can send these predefined account operations, with its own browser origin.
  static const _request =
      '''
    if (window !== window.top || location.origin !== '${AnimeThemesBrowser.site}') return null;
    const response = await fetch('${AnimeThemesProvider.graphqlEndpoint}', {
      method: 'POST', credentials: 'include', redirect: 'error',
      headers: {'Content-Type':'application/json', 'Accept':'application/json'},
      body: JSON.stringify({query, variables})
    });
    if (!response.ok) return {status:response.status, retryAfter:response.headers.get('Retry-After')};
    return {status:response.status, body:await response.json()};
  ''';

  @override
  Future<Map<Object?, Object?>> request(
    String query,
    Map<String, Object?> variables,
  ) async {
    final window = _window;
    final controller = window?.webViewController;
    if (window == null || window.closed || controller == null) {
      throw ThemesFailure.cancelled;
    }
    final result = await controller
        .callAsyncJavaScript(
          functionBody: _request,
          arguments: {'query': query, 'variables': variables},
        )
        .timeout(const Duration(seconds: 20));
    if (window.closed) throw ThemesFailure.cancelled;
    final value = result?.value;
    if (value is! Map || value['status'] == null) {
      throw ThemesFailure.service;
    }
    if (value['status'] == 429) {
      throw ThemesBrowserRateLimit(value['retryAfter'] as String?);
    }
    final body = value['body'];
    if (body is! Map<Object?, Object?>) throw ThemesFailure.service;
    return body;
  }

  @override
  Future<void> close({required bool forget}) async {
    final window = _window;
    _window = null;
    final environment = _environment ?? (forget ? await _create() : null);
    _environment = null;
    try {
      if (window != null && !window.closed && window.isOpened()) {
        await window.close().timeout(const Duration(seconds: 5));
      }
    } finally {
      try {
        if (forget && environment != null) {
          final jar = CookieManager.instance(webViewEnvironment: environment);
          if (!await jar.deleteAllCookies()) throw ThemesFailure.storage;
        }
      } finally {
        if (environment != null) {
          try {
            await environment.dispose();
          } on MissingPluginException {
            // flutter_inappwebview_windows 0.6.0 constructs the disposal
            // channel from its factory ID instead of the new environment ID.
            await MethodChannel(
              'com.pichillilorenzo/flutter_webview_environment_${environment.id}',
            ).invokeMethod<void>('dispose');
          }
        }
      }
    }
  }
}

class _ThemesWindow extends InAppBrowser {
  _ThemesWindow({required super.webViewEnvironment});

  final loaded = Completer<ThemesFailure?>();
  bool closed = false;

  @override
  Future<NavigationActionPolicy> shouldOverrideUrlLoading(
    NavigationAction action,
  ) async => AnimeThemesBrowser.accepts(action.request.url)
      ? NavigationActionPolicy.ALLOW
      : NavigationActionPolicy.CANCEL;

  @override
  void onLoadStop(WebUri? url) {
    if (!loaded.isCompleted && AnimeThemesBrowser.accepts(url)) {
      loaded.complete(null);
    }
  }

  @override
  void onReceivedError(WebResourceRequest request, WebResourceError error) {
    if (request.isForMainFrame == true && !loaded.isCompleted) {
      loaded.complete(ThemesFailure.unavailable);
    }
  }

  @override
  void onExit() {
    closed = true;
    if (!loaded.isCompleted) loaded.complete(ThemesFailure.cancelled);
  }
}
