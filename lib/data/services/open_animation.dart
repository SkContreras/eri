/// The Store and community importer recognize the same three works. An
/// arbitrary file on Commons does not inherit the terms of these works.
enum OpenAnimation {
  llamaDrama(
    'Llama Drama',
    'Caminandes-_Llama_Drama_-_Short_Movie.ogv',
    'd/d0',
    'Pablo Vazquez, Beorn Leonard, Francesco Siddi, Jan Morgenstern',
  ),
  granDillama(
    'Gran Dillama',
    'Caminandes,_Gran_Dillama_-_Blender_Foundation.webm',
    '8/8b',
    'Blender Foundation / Blender Institute',
    shareAlike: true,
  ),
  llamigos(
    'Llamigos',
    'Caminandes_3_-_Llamigos_-_Blender_Animated_Short.webm',
    'a/ab',
    'Blender Foundation, Pablo Vazquez, Torin Borrowdale, Sander Houtman',
  );

  const OpenAnimation(
    this.title,
    this.filename,
    this._folder,
    this.credits, {
    this.shareAlike = false,
  });

  final String title, filename, _folder, credits;
  final bool shareAlike;

  String get license => shareAlike ? 'CC BY-SA 3.0' : 'CC BY 3.0';
  String get licenseUrl =>
      'https://creativecommons.org/licenses/${shareAlike ? 'by-sa' : 'by'}/3.0/';
  String get page => 'https://commons.wikimedia.org/wiki/File:$filename';
  Uri get media => Uri.https(
    'upload.wikimedia.org',
    '/wikipedia/commons/$_folder/$filename',
  );

  /// Only compare identifiers. Never fetch, persist or play the supplied URL.
  static OpenAnimation? recognize(Uri uri) {
    if (uri.scheme != 'https' ||
        uri.hasPort ||
        uri.userInfo.isNotEmpty ||
        uri.authority.contains('@') ||
        uri.hasQuery) {
      return null;
    }
    final path = uri.pathSegments;
    for (final film in values) {
      if (uri.host == 'commons.wikimedia.org' &&
          path.length == 2 &&
          path.first == 'wiki' &&
          path.last.replaceAll(' ', '_') == 'File:${film.filename}') {
        return film;
      }
      if (uri.host == film.media.host &&
          path.length == 5 &&
          path.join('/') == film.media.pathSegments.join('/')) {
        return film;
      }
    }
    return null;
  }
}
