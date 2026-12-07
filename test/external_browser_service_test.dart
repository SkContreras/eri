import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/external_browser_service.dart';

void main() {
  test('restores original XDG values, including empty and unset values', () {
    final result = ExternalBrowserService.desktopEnvironment({
      'SAMEERI_XDG_ISOLATED': '1',
      'XDG_CONFIG_HOME': '/isolated/config',
      'XDG_DATA_HOME': '/isolated/data',
      'XDG_CACHE_HOME': '/isolated/cache',
      'XDG_STATE_HOME': '/isolated/state',
      'SAMEERI_ORIGINAL_XDG_CONFIG_HOME': '/desktop/config',
      'SAMEERI_ORIGINAL_XDG_CACHE_HOME': '',
      'PATH': '/usr/bin',
    });
    expect(result, {
      'XDG_CONFIG_HOME': '/desktop/config',
      'XDG_CACHE_HOME': '',
      'PATH': '/usr/bin',
    });
  });

  test('restores desktop graphics backend independently of XDG', () {
    expect(ExternalBrowserService.desktopEnvironment({
      'SAMEERI_GRAPHICS_ISOLATED': '1', 'GDK_BACKEND': 'x11',
      'SAMEERI_GRAPHICS_BACKEND': 'auto',
    }), isEmpty);
    expect(ExternalBrowserService.desktopEnvironment({
      'SAMEERI_GRAPHICS_ISOLATED': '1', 'GDK_BACKEND': 'x11',
      'SAMEERI_ORIGINAL_GDK_BACKEND': 'wayland',
    }), {'GDK_BACKEND': 'wayland'});
  });

  test('leaves a normal environment unchanged', () {
    final input = {'XDG_CONFIG_HOME': '/desktop/config'};
    expect(ExternalBrowserService.desktopEnvironment(input), input);
  });

  test('rejects unsupported schemes and malformed web links', () async {
    expect(await ExternalBrowserService.open(Uri.parse('javascript:alert(1)')), isFalse);
    expect(await ExternalBrowserService.open(Uri.parse('https:')), isFalse);
  });
}
