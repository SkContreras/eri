import 'dart:async';

import 'package:jiruhub/services/media/preview_diagnostics.dart';
import 'package:jiruhub/services/media/trailer_provider_backoff.dart';

/// Wait only when the provider has given a temporary limit. An ordinary
/// "no match" must not poll the catalog or replace a manual selection.
class DetailMetadataRetry {
  DetailMetadataRetry({
    TrailerProviderBackoff? backoff,
    DateTime Function()? clock,
  }) : _backoff = backoff ?? TrailerProviderBackoff.shared,
       _clock = clock ?? DateTime.now;

  final TrailerProviderBackoff _backoff;
  final DateTime Function() _clock;
  Timer? _timer;
  static const _grace = Duration(milliseconds: 600);
  static const _maxAttempts = 2;

  bool schedule({
    required int attempt,
    required bool Function() current,
    required void Function() retry,
    required void Function(bool) waiting,
  }) {
    cancel();
    const provider = PreviewDiagnosticProvider.anilist;
    final until = _backoff.retryAt(provider);
    if (attempt >= _maxAttempts || until == null || !current()) return false;
    waiting(true);
    void waitUntil(DateTime deadline) {
      _timer = Timer(deadline.difference(_clock()) + _grace, () {
        _timer = null;
        if (current()) {
          // Another request may have extended the limit during the wait.
          final next = _backoff.retryAt(provider);
          if (next != null) {
            waitUntil(next);
            return;
          }
          waiting(false);
          retry();
        } else {
          waiting(false);
        }
      });
    }

    waitUntil(until);
    return true;
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
  }
}
