import 'package:jiruhub/edition.dart';
import 'dart:io';
import 'package:jiruhub/services/profiles/profile_book.dart';

import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as path;

class JiruHubDirectory {
  static late final String _profile;
  static late final String root;
  static ProfileBook? profiles;
  static String get profileId => profiles?.activeId ?? 'local';
  static late final String _cache;

  static Future<void> ensureInitialized({
    Future<String> Function(List<LocalProfile>)? choose,
    Directory? documentsDirectory,
    Directory? cacheDirectory,
  }) async {
    final paths = await Future.wait<Directory>([
      if (documentsDirectory != null)
        Future.value(documentsDirectory)
      else if (Platform.isWindows)
        getApplicationSupportDirectory()
      else
        getApplicationDocumentsDirectory(),
      if (cacheDirectory != null)
        Future.value(cacheDirectory)
      else if (Platform.isWindows)
        getApplicationCacheDirectory()
      else
        getTemporaryDirectory(),
    ]);
    // Never inherit executable scripts or permissions from the desktop ZIP.
    const folder = const bool.fromEnvironment('ERI_READER_TRIAL') && !isStoreEdition ? 'jiruhub-lector-pruebas' : isStoreEdition ? 'jiruhub-store' : 'jiruhub';
    final profile = path.join(paths.first.path, folder);
    final cache = path.join(paths.last.path, folder);
    await Future.wait([
      for (final dir in {profile, cache})
        Directory(dir).create(recursive: true),
    ]);
    root = profile;
    final book = await ProfileBook.open(root, choose: choose);
    profiles = book;
    _profile = book.active.directory(root);
    _cache = book.active.directory(cache);
    if (!book.active.original) {
      await Future.wait([
        for (final dir in {_profile, _cache})
          Directory(dir).create(recursive: true),
      ]);
    }
  }

  // Path reads also occur during rendering, logging and cookie lookup.
  static String get getDirectory => _profile;
  static String get getCacheDirectory => _cache;
}
