import 'dart:async';

import 'package:dio/dio.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/public_source_page.dart';
import 'package:jiruhub/models/extension.dart';

/// One optional background job at a time, behind actual catalog requests.
/// Switching queries, hiding the page or revoking access cancels the work.
class DiscoverPreconnect {
  final _seen = <String>{};
  DiscoverCancellation? _generation;

  void cancel() {
    _generation?.cancel();
    _generation = null;
  }

  void start({
    required Iterable<Extension> sources,
    required DiscoverRequestScheduler scheduler,
    required bool Function() enabled,
    required bool Function(Extension) allowed,
    required Future<void> Function(Uri, CancelToken) head,
  }) {
    cancel();
    if (!enabled()) return;
    final generation = _generation = DiscoverCancellation();
    final queued = <String>{};
    for (final source in sources) {
      // Imported pages have an isolated transport and cannot reuse this pool.
      if (!allowed(source) || source.package.startsWith('urlsource.')) continue;
      final site = Uri.tryParse(source.webSite);
      if (site == null ||
          site.scheme != 'https' ||
          !PublicSourcePage.validUri(site)) {
        continue;
      }
      if (_seen.contains(site.origin) || !queued.add(site.origin)) continue;
      final origin = Uri.parse(site.origin);
      unawaited(
        scheduler
            .schedule<void>(origin, generation, () async {
              if (!enabled() || !allowed(source)) return;
              _seen.add(site.origin);
              final token = CancelToken();
              final detach = DiscoverCancellation.current!.onCancel(
                token.cancel,
              );
              try {
                await head(origin, token);
              } finally {
                detach();
              }
            }, background: true)
            .catchError((Object _) {
              // A failed or unsupported HEAD must never fail a catalog search.
            }),
      );
    }
  }
}
