enum TrailerErrorKind { loadTimeout, playback, unsupported, unavailable }

class TrailerError implements Exception {
  const TrailerError(this.kind, {this.code});
  final TrailerErrorKind kind;
  final Object? code;

  @override
  String toString() => 'TrailerError(${kind.name})';
}
