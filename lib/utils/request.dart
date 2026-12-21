import 'package:cookie_jar/cookie_jar.dart';
import 'package:jiruhub/edition.dart';
import 'package:dio/dio.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';
import 'package:flutter_socks_proxy/socks_proxy.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/log.dart';
import 'package:jiruhub/utils/extension_transport.dart';
import 'package:jiruhub/utils/buffered_cookie_storage.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/settings_validation.dart';

late final Dio dio;

class MiruRequest {
  static final _storage = BufferedCookieStorage(
    FileStorage("${JiruHubDirectory.getDirectory}/.cookies/"),
    onError: _storageError,
  );
  static final _cookieJar = PersistCookieJar(
    ignoreExpires: true,
    storage: _storage,
  );

  static void _storageError(Object error) {
    logger.warning('Could not persist cookies (${error.runtimeType})');
  }

  static Future<void> flushCookies() async {
    if (!_isInitialized) return;
    try {
      await _storage.flush();
    } catch (error) {
      _storageError(error);
    }
  }

  static bool _direct = false;
  static bool get canPreconnect =>
      _isInitialized &&
      _direct &&
      JiruHubStorage.getSetting(SettingKey.discoverPreconnect) == true;

  static int get discoveryLimit {
    final value = JiruHubStorage.getSetting(SettingKey.discoverConcurrency);
    if (isTvEdition) return value == 1 ? 1 : 2;
    return value is int && const {3, 5, 6}.contains(value) ? value : 5;
  }

  static void refreshConcurrency() =>
      DiscoverRequestScheduler.shared.setConcurrency(discoveryLimit);

  static bool _isInitialized = false;

  static Future<void> ensureInitialized() async {
    if (_isInitialized) return;
    dio = Dio(BaseOptions(connectTimeout: defaultConnectTimeout));
    refreshConcurrency();
    final cookieManager = CookieManager(_cookieJar);
    dio.interceptors.add(cookieManager);
    refreshProxy();
    _isInitialized = true;
  }

  static void refreshProxy() {
    final Object? type = JiruHubStorage.getSetting(SettingKey.proxyType);
    final proxy = SettingsValidation.proxyDirective(
      type,
      JiruHubStorage.getSetting(SettingKey.proxy),
    );

    if (!_isInitialized) {
      SocksProxy.initProxy(proxy: proxy);
    } else {
      SocksProxy.setProxy(proxy);
    }
    _direct = proxy == 'DIRECT';
    // Never reuse an idle socket from a previous proxy configuration.
    // flutter_socks_proxy 0.0.3 opens a new HTTPS tunnel for each request.
    final previous = dio.httpClientAdapter;
    dio.httpClientAdapter = ExtensionTransport(
      idleTimeout: _direct ? connectionIdleTimeout : const Duration(seconds: 3),
    );
    previous.close();
  }

  static Future<void> cleanCookie(String url) async {
    await _cookieJar.delete(Uri.parse(url));
    await _storage.flush();
  }

  static Future<void> setCookie(String cookies, String url) async {
    final cookieList = cookies.split(';');
    for (final cookie in cookieList) {
      await _cookieJar.saveFromResponse(Uri.parse(url), [
        Cookie.fromSetCookieValue(cookie),
      ]);
    }
    await _storage.flush();
  }

  static Future<String> getCookie(String url) async {
    final cookies = await _cookieJar.loadForRequest(Uri.parse(url));
    return cookies.map((e) => e.toString()).join(';');
  }
}
