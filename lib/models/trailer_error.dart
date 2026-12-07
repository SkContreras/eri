enum TrailerErrorKind { loadTimeout, playback, unsupported, unavailable }

class TrailerError implements Exception {
  const TrailerError(this.kind);
  final TrailerErrorKind kind;

  @override
  String toString() => 'TrailerError(${kind.name})';
}
