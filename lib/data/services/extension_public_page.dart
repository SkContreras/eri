import 'package:flutter/services.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/extension_parse_pool.dart';
import 'package:quickjs_engine/quickjs_engine.dart';

/// The worker runs only the pure helpers from the packaged URL adapter.
/// Page text, source URLs and provider scripts are never evaluated as code.
abstract final class ExtensionPublicPage {
  static Future<String> parse(
    Object owner,
    String html,
    String page,
    String source,
    DiscoverCancellation? cancellation,
  ) async {
    if (html.length > 1200000) throw const FormatException('Page too large');
    cancellation?.throwIfCancelled();
    final template = await rootBundle.loadString(
      'assets/js/url_source_adapter.js',
    );
    final end = template.indexOf('export default class extends Extension');
    if (end < 0) throw StateError('Missing URL adapter');
    final code = template
        .substring(0, end)
        .replaceFirst('__ERI_SOURCE_URL__', """sendMessage('origin','null')""")
        .replaceFirst('__ERI_SOURCE_NAME__', "''");
    return ExtensionParsePool.shared.run(
      owner,
      _job(code, html, page, source),
      cancellation: cancellation,
    );
  }

  static String Function() _job(
    String code,
    String html,
    String page,
    String source,
  ) =>
      () => _summarize(code, html, page, source);

  static String _summarize(
    String code,
    String html,
    String page,
    String source,
  ) {
    // Each job owns its native context. No network or persistent bridge.
    final vm = QuickJsRuntime2(memoryLimit: 64 * 1024 * 1024);
    final id = vm.getEngineInstanceId();
    try {
      vm.onMessage('origin', (_) => source);
      vm.onMessage('page', (_) => page);
      vm.onMessage('body', (_) => html);
      final value = vm.evaluate('''$code
        JSON.stringify(summarizePage(sendMessage('body','null'),sendMessage('page','null')));
      ''');
      if (value.isError) throw FormatException(value.stringResult);
      return value.stringResult;
    } finally {
      vm.dispose();
      JavascriptRuntime.channelFunctionsRegistered.remove(id);
      vm.localContext.clear();
      vm.dartContext.clear();
    }
  }
}
