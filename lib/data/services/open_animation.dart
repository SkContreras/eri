/// The Store and community importer recognize the same three works. An
/// arbitrary file on Commons does not inherit the terms of these works.
enum OpenAnimation {
  llamaDrama(
    'Llama Drama',
    'Caminandes-_Llama_Drama_-_Short_Movie.ogv',
    'd/d0',
    'Pablo Vazquez, Beorn Leonard, Francesco Siddi, Jan Morgenstern',
    90,
    31428271,
    '4535b56f9e429a1b84e327b5fd752e53940ffb25741ddd012f2aee8dcbdfb0cb',
  ),
  granDillama(
    'Gran Dillama',
    'Caminandes,_Gran_Dillama_-_Blender_Foundation.webm',
    '8/8b',
    'Blender Foundation / Blender Institute',
    146,
    68626328,
    'b268522f1cbab9807ad3681f3cbb0d308744dc30919dc88e543018d08a5ce6dd',
    shareAlike: true,
  ),
  llamigos(
    'Llamigos',
    'Caminandes_3_-_Llamigos_-_Blender_Animated_Short.webm',
    'a/ab',
    'Blender Foundation, Pablo Vazquez, Torin Borrowdale, Sander Houtman',
    150,
    59968030,
    '0fa2c62bc28e5f93ce6fed296efce050b22f0d5d57b568b2c2d4d5345685f1e7',
  );

  const OpenAnimation(
    this.title,
    this.filename,
    this._folder,
    this.credits,
    this.seconds,
    this.bytes,
    this.sha256, {
    this.shareAlike = false,
  });

  final String title, filename, _folder, credits;
  final int seconds, bytes;
  final String sha256;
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
