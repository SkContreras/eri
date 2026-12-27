import 'dart:async';

import 'package:jiruhub/services/windows_timings.dart';

/// Preview commands stopped waiting. Only the real native acknowledgement
/// can release the playback lease. Exit must keep the recovery marker.
class PreviewReleaseTimeout implements Exception {
  const PreviewReleaseTimeout();
}

/// Coordinates application-owned playback cleanup before a cancelable exit.
/// Completion describes the registered Dart operations, not native thread exit.
class PlaybackShutdown {
  PlaybackShutdown({WindowsTimings? timings})
    : _timings = timings ?? WindowsTimings.shared;
  final WindowsTimings _timings;

  static final shared = PlaybackShutdown();

  final _registrations = <PlaybackShutdownRegistration>{};
  bool _isShuttingDown = false;
  Future<void>? _shutdown;

  bool get isShuttingDown => _isShuttingDown;

  PlaybackShutdownRegistration register({
    required String name,
    required Future<void> Function() close,
  }) {
    if (_isShuttingDown) {
      throw StateError('Playback shutdown has already started.');
    }
    final registration = PlaybackShutdownRegistration._(this, name, close);
    _registrations.add(registration);
    return registration;
  }

  /// Closes admission before invoking any owner, then waits for every owner.
  /// Failed registrations remain tracked even when their widgets are gone.
  Future<void> shutdown() {
    final existing = _shutdown;
    if (existing != null) return existing;
    _isShuttingDown = true;
    final done = Completer<void>();
    _shutdown = done.future;
    final owners = List<PlaybackShutdownRegistration>.of(_registrations);
    final failures = <PlaybackShutdownFailure>[];
    Future.wait(
      owners.map((owner) async {
        try {
          await owner.close();
        } catch (error, stack) {
          failures.add(PlaybackShutdownFailure(owner.name, error, stack));
        }
      }),
    ).then((_) {
      if (failures.isEmpty) {
        done.complete();
      } else {
        done.completeError(PlaybackShutdownException(failures));
      }
    });
    return done.future;
  }
}

/// The owner calls [close] during normal disposal as well as application exit.
/// There is deliberately no unregister operation that could drop pending work.
class PlaybackShutdownRegistration {
  PlaybackShutdownRegistration._(this._owner, this.name, this._close);

  final PlaybackShutdown _owner;
  final String name;
  final Future<void> Function() _close;
  final _closeRequested = Completer<void>();
  Future<void>? _closing;

  bool get isClosing => _closing != null;

  /// Lets an owner cancel admission waits before it has allocated a resource.
  Future<void> get whenClosing => _closeRequested.future;

  Future<void> close() {
    final existing = _closing;
    if (existing != null) return existing;
    // Store the Future before invoking user code, including reentrant calls.
    final done = Completer<void>();
    _closing = done.future;
    _closeRequested.complete();
    // Keep identifiers fixed even if a future owner has a per-title name.
    final operation = switch (name) {
      'featured-preview' => WindowsOperation.previewClose,
      'music' => WindowsOperation.musicClose,
      'Online episode' => WindowsOperation.episodeClose,
      'Local episode' => WindowsOperation.offlineClose,
      'extension-web' => WindowsOperation.webClose,
      _ => WindowsOperation.otherClose,
    };
    _owner._timings
        .measure<void>(operation, _close)
        .then(
          (_) {
            _owner._registrations.remove(this);
            done.complete();
          },
          onError: (Object error, StackTrace stack) {
            // A later application exit must observe an earlier cleanup failure.
            done.completeError(error, stack);
          },
        );
    return done.future;
  }
}

class PlaybackShutdownFailure {
  const PlaybackShutdownFailure(this.owner, this.error, this.stackTrace);
  final String owner;
  final Object error;
  final StackTrace stackTrace;
}

class PlaybackShutdownException implements Exception {
  PlaybackShutdownException(Iterable<PlaybackShutdownFailure> failures)
    : failures = List.unmodifiable(failures);

  final List<PlaybackShutdownFailure> failures;

  bool get onlyPreviewTimeouts =>
      failures.isNotEmpty &&
      failures.every(
        (failure) =>
            failure.owner == 'featured-preview' &&
            failure.error is PreviewReleaseTimeout,
      );

  @override
  String toString() =>
      'Playback cleanup failed: '
      '${failures.map((failure) => '${failure.owner}: ${failure.error}').join('; ')}';
}
