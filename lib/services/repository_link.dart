/// Only a GitHub project, optionally with a package ID and a pinned digest.
/// An OS activation can never supply an arbitrary server, file or command.
class RepositoryLink {
  const RepositoryLink._(this.index, this.package, this.digest);

  final Uri index;
  final String? package, digest;

  static final _route = RegExp(
    r'^sameeri://extensiones/([a-zA-Z0-9][a-zA-Z0-9-]{0,38})/'
    r'([a-zA-Z0-9][a-zA-Z0-9_.-]{0,99})'
    r'(?:/([a-zA-Z0-9][a-zA-Z0-9_.-]{0,127})/([a-f0-9]{64}))?$',
  );

  static RepositoryLink? parse(String value) {
    if (value.length > 400 || value.contains('..')) return null;
    final match = _route.firstMatch(value);
    if (match == null || match.end != value.length) return null;
    return RepositoryLink._(
      Uri.https(
        'raw.githubusercontent.com',
        '/${match[1]!}/${match[2]!}/main/index.json',
      ),
      match[3],
      match[4],
    );
  }
}
