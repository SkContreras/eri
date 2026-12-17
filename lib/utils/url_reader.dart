import 'package:flutter/services.dart';
import 'package:jiruhub/edition.dart';

/// The importer, saved-source migration and off-thread parser must agree on
/// which reader to use. The Store build contains only the generic asset.
Future<String> loadUrlReader() async {
  final reader = await rootBundle.loadString('assets/js/url_source_adapter.js');
  if (isStoreEdition) return reader;
  final rules = await rootBundle.loadString('assets/desktop/site_rules.js');
  return reader.replaceFirst('const siteRules = null;', rules);
}
