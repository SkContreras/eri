enum TrailerErrorKind { loadTimeout, playback, unsupported, unavailable, infrastructure, protocolError, graphics, circuitOpen }

enum PreviewFailureReason {
  invalidReference, html5, unavailableReference, embeddingDenied, clientIdentity,
  autoplayBlocked, rateLimited, timeout, nativeInfrastructure, graphics,
  circuitOpen, unsupported, playback, unavailable, playerBusy, protocolError, unknown,
}

class TrailerError implements Exception {
  const TrailerError(this.kind, {this.code});
  final TrailerErrorKind kind;
  final Object? code;

  PreviewFailureReason get reason {
    if (kind == TrailerErrorKind.infrastructure) return PreviewFailureReason.nativeInfrastructure;
    if (kind == TrailerErrorKind.graphics) return PreviewFailureReason.graphics;
    if (kind == TrailerErrorKind.circuitOpen) return PreviewFailureReason.circuitOpen;
    switch (code) {
      case 2: case 'invalidVideoId': return PreviewFailureReason.invalidReference;
      case 5: return PreviewFailureReason.html5;
      case 100: return PreviewFailureReason.unavailableReference;
      case 101: case 150: return PreviewFailureReason.embeddingDenied;
      case 153: return PreviewFailureReason.clientIdentity;
      case 429: return PreviewFailureReason.rateLimited;
      case 'autoplayBlocked': return PreviewFailureReason.autoplayBlocked;
      case 'invalidOrigin': return PreviewFailureReason.clientIdentity;
      case 'playerBusy': return PreviewFailureReason.playerBusy;
      case 'playerCommand': return PreviewFailureReason.nativeInfrastructure;
      case 'apiLoad': return PreviewFailureReason.playback;
      case 'unknown': return PreviewFailureReason.unknown;
    }
    return switch (kind) {
      TrailerErrorKind.loadTimeout => PreviewFailureReason.timeout,
      TrailerErrorKind.protocolError => PreviewFailureReason.protocolError,
      TrailerErrorKind.unsupported => PreviewFailureReason.unsupported,
      TrailerErrorKind.unavailable => PreviewFailureReason.unavailable,
      _ => PreviewFailureReason.playback,
    };
  }

  bool get countsForCircuit => const {
    PreviewFailureReason.nativeInfrastructure, PreviewFailureReason.protocolError,
    PreviewFailureReason.unknown,
  }.contains(reason);

  bool get retryAlternative => const {
    PreviewFailureReason.invalidReference, PreviewFailureReason.unavailableReference,
    PreviewFailureReason.embeddingDenied,
  }.contains(reason);

  @override
  String toString() => 'TrailerError(${reason.name})';
}
