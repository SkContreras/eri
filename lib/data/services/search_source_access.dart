import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

/// Recheck the current permission at both query and navigation boundaries.
class SearchSourceAccess {
  static bool adultAllowed() {
    // Before settings are ready, or if storage fails, keep adult sources
    // disabled. Saved library/history cards must still render normally.
    try { return JiruHubStorage.getSetting(SettingKey.enableNSFW) == true; }
    catch (_) { return false; }
  }

  static bool allows(Extension? extension, {required bool adultAllowed}) =>
      extension != null && (!extension.nsfw || adultAllowed);

  static bool canOpen(String package) {
    final extension = ExtensionUtils.runtimes[package]?.extension;
    if (extension == null) return false;
    return allows(extension, adultAllowed: adultAllowed());
  }
}
