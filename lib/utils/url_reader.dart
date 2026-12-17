import 'package:flutter/services.dart';
import 'package:jiruhub/edition.dart';

// Saved sources are compared against LF-normalized text during approval.
Future<String> _readerAsset(String path) async =>
    (await rootBundle.loadString(path)).replaceAll('\r\n', '\n');

/// The importer, saved-source migration and off-thread parser must agree on
/// which reader to use. The Store build contains only the generic asset.
Future<String> loadUrlReader({bool includeDesktopRules = true}) async {
  final reader = await _readerAsset('assets/js/url_source_adapter.js');
  if (isStoreEdition || !includeDesktopRules) return reader;
  final rules = await _readerAsset('assets/desktop/site_rules.js');
  return reader.replaceFirst('const siteRules = null;', rules);
}
