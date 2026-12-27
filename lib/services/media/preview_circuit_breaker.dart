import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/models/trailer_error.dart';

class PreviewCircuitBreaker {
  PreviewCircuitBreaker({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;
  static final shared = PreviewCircuitBreaker();
  static const threshold = 3;
  static const cooldown = Duration(minutes: 5);
  final DateTime Function() _clock;
  final _failures = <TrailerSource, int>{};
  final _until = <TrailerSource, DateTime>{};
  final _nativeUntil = <TrailerSource, DateTime>{};
  final _identityBlocked = <TrailerSource>{};

  int failures(TrailerSource source) => _failures[source] ?? 0;
  bool allows(TrailerSource source) {
    if (_identityBlocked.contains(source)) return false;
    final nativeUntil = _nativeUntil[source];
    if (nativeUntil != null && _clock().isBefore(nativeUntil)) return false;
    final until = _until[source];
    return until == null || !_clock().isBefore(until);
  }

  void success(TrailerSource source) {
    if (_identityBlocked.contains(source)) return;
    _failures.remove(source);
    _until.remove(source);
  }

  void failure(TrailerSource source, TrailerError error) {
    if (source == TrailerSource.youtube && error.reason == PreviewFailureReason.clientIdentity) {
      _identityBlocked.add(source);
      return;
    }
    if (error.reason == PreviewFailureReason.graphics ||
        error.kind == TrailerErrorKind.infrastructure &&
            const {'nativeTimeout', 'processExited', 'nativeCreation'}.contains(error.code)) {
      // A late playing event cannot undo a native fault in another surface.
      _nativeUntil[source] = _clock().add(cooldown);
      return;
    }
    if (!error.countsForCircuit) return;
    final count = failures(source) + 1;
    _failures[source] = count > threshold ? threshold : count;
    if (count >= threshold) _until[source] = _clock().add(cooldown);
  }
}
