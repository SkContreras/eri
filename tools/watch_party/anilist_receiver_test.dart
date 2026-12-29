// Test fixture for verify_anilist.mjs. No AniList requests or profile access.
import 'dart:io';

import 'package:jiruhub/services/accounts/anilist_oauth.dart';

Future<void> main() async {
  final receiver = AniListLoopback();
  final token = await receiver.authorize((uri) async {
    stdout.writeln(uri.queryParameters['state']);
    return true;
  }, timeout: const Duration(seconds: 18));
  if (token != 'eyJtb2NrIjoxfQ.ZHVtbXk.c2FtcGxl') {
    exitCode = 1;
  }
}
