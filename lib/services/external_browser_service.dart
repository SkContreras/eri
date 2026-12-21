import 'package:jiruhub/edition.dart';
import 'dart:io';

import 'package:url_launcher/url_launcher.dart';

/// Opens external URIs using the user's desktop environment, not ERI's profile.
class ExternalBrowserService {
  static const _xdgKeys = [
    'XDG_CONFIG_HOME',
    'XDG_CACHE_HOME',
    'XDG_DATA_HOME',
    'XDG_STATE_HOME',
  ];

  /// Preserve the distinction between unset variables and empty values.
  static Map<String, String> desktopEnvironment(Map<String, String> source) {
    final result = Map<String, String>.of(source);
    if (result.remove('SAMEERI_GRAPHICS_ISOLATED') == '1') {
      final original = result.remove('SAMEERI_ORIGINAL_GDK_BACKEND');
      if (original == null) {
        result.remove('GDK_BACKEND');
      } else {
        result['GDK_BACKEND'] = original;
      }
      result.remove('SAMEERI_GRAPHICS_BACKEND');
    }
    if (source['SAMEERI_XDG_ISOLATED'] != '1') return result;
    for (final key in _xdgKeys) {
      final original = result.remove('SAMEERI_ORIGINAL_$key');
      if (original == null) {
        result.remove(key);
      } else {
        result[key] = original;
      }
    }
    result.remove('SAMEERI_XDG_ISOLATED');
    return result;
  }

  /// Use the desktop's URI association. xdg-open may otherwise give an
  /// inherited BROWSER command precedence over the chosen HTTPS handler.
  static Future<bool> openLinux(
    Uri uri,
    Map<String, String> source,
    Future<int> Function(String, List<String>, Map<String, String>) run,
  ) async {
    final environment = desktopEnvironment(source);
    if (uri.scheme == 'https' || uri.scheme == 'http') {
      environment.remove('BROWSER');
      try {
        if (await run('gio', ['open', uri.toString()], environment) == 0) {
          return true;
        }
      } on ProcessException {
        // Minimal desktops may ship xdg-utils without the GIO CLI.
      }
    } else if (uri.scheme != 'file') {
      return false;
    }
    return await run('xdg-open', [uri.toString()], environment) == 0;
  }

  static Future<bool> open(Uri uri) async {
    if (isTvEdition) return false;
    // HTTP(S) links and local file/directory actions use the desktop handler.
    if (!const {'http', 'https', 'file'}.contains(uri.scheme)) return false;
    if ((uri.scheme == 'http' || uri.scheme == 'https') && uri.host.isEmpty) {
      return false;
    }
    try {
      if (Platform.isLinux) {
        return await openLinux(uri, Platform.environment, (
          command,
          arguments,
          environment,
        ) async {
          final result = await Process.run(
            command,
            arguments,
            environment: environment,
            includeParentEnvironment: false,
            runInShell: false,
          );
          return result.exitCode;
        });
      }
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } on Exception {
      return false;
    }
  }

  static Future<bool> openWeb(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !const {'http', 'https'}.contains(uri.scheme)) {
      return false;
    }
    return open(uri);
  }
}
