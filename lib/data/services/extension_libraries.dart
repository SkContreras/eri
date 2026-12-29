import 'package:flutter/services.dart';
import 'package:jiruhub/data/services/extension_javascript_runtime.dart';

/// The asset bundle caches the three sources. A VM compiles only a library
/// whose global is actually read (including a computed property access).
abstract final class ExtensionLibraries {
  static Future<void> install(ExtensionJavascriptRuntime runtime) async {
    installSources(runtime, await loadSources());
  }

  static Future<Map<String, String>> loadSources() async {
    const assets = {
      'CryptoJS': 'CryptoJS.min.js',
      'JSEncrypt': 'jsencrypt.min.js',
      'md5': 'md5.min.js',
    };
    return Map.fromIterables(
      assets.keys,
      await Future.wait(
        assets.values.map((file) => rootBundle.loadString('assets/js/$file')),
      ),
    );
  }

  // A worker has no access to the Flutter asset bundle. Only the same three
  // packaged libraries are passed to it, never a source-provided loader.
  static void installSources(
    ExtensionJavascriptRuntime runtime,
    Map<String, String> sources,
  ) {
    runtime.onMessage('bundledLibrary', (name) => sources[name]);
    final result = runtime.evaluate(r'''
      var window = (global = globalThis);
      ((host, evaluate, send) => {
        for (const name of ['CryptoJS', 'JSEncrypt', 'md5']) {
          const set = value => Object.defineProperty(host, name, {
            value, writable:true, enumerable:true, configurable:true
          });
          Object.defineProperty(host, name, {
            configurable:true, enumerable:true, set,
            get() {
              // The UMD loader assigns its result back to this global.
              // Only a packaged source can come from this synchronous channel.
              const code = send('bundledLibrary', JSON.stringify(name));
              delete host[name];
              evaluate(code);
              return host[name];
            }
          });
        }
      })(globalThis, eval, sendMessage);
    ''');
    if (result.isError) throw StateError(result.stringResult);
  }
}
