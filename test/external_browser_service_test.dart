import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/external_browser_service.dart';

void main() {
  test(
    'uses the desktop handler even with a conflicting browser override',
    () async {
      final uri = Uri.parse('https://example.org/a?q=one%20two&lang=es');
      final calls = <String>[];
      final env = {
        'BROWSER': 'firefox',
        'SAMEERI_XDG_ISOLATED': '1',
        'XDG_CONFIG_HOME': '/isolated',
        'SAMEERI_ORIGINAL_XDG_CONFIG_HOME': '/desktop',
      };
      expect(
        await ExternalBrowserService.openLinux(uri, env, (
          exe,
          args,
          vars,
        ) async {
          calls.add(exe);
          expect(vars, {'XDG_CONFIG_HOME': '/desktop'});
          expect(args, ['open', uri.toString()]);
          return 0;
        }),
        isTrue,
      );
      expect(calls, ['gio']);
      expect(env['BROWSER'], 'firefox');
    },
  );

  test('falls back to the system opener without invoking a shell', () async {
    final uri = Uri.parse('https://example.org/');
    final calls = <String>[];
    expect(
      await ExternalBrowserService.openLinux(uri, {}, (exe, args, vars) async {
        calls.add(exe);
        if (exe == 'gio') return 1;
        expect(args, [uri.toString()]);
        return 0;
      }),
      isTrue,
    );
    expect(calls, ['gio', 'xdg-open']);
  });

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
    expect(
      ExternalBrowserService.desktopEnvironment({
        'SAMEERI_GRAPHICS_ISOLATED': '1',
        'GDK_BACKEND': 'x11',
        'SAMEERI_GRAPHICS_BACKEND': 'auto',
      }),
      isEmpty,
    );
    expect(
      ExternalBrowserService.desktopEnvironment({
        'SAMEERI_GRAPHICS_ISOLATED': '1',
        'GDK_BACKEND': 'x11',
        'SAMEERI_ORIGINAL_GDK_BACKEND': 'wayland',
      }),
      {'GDK_BACKEND': 'wayland'},
    );
  });

  test('leaves a normal environment unchanged', () {
    final input = {'XDG_CONFIG_HOME': '/desktop/config'};
    expect(ExternalBrowserService.desktopEnvironment(input), input);
  });

  test('rejects unsupported schemes and malformed web links', () async {
    expect(
      await ExternalBrowserService.open(Uri.parse('javascript:alert(1)')),
      isFalse,
    );
    expect(await ExternalBrowserService.open(Uri.parse('https:')), isFalse);
  });
}
