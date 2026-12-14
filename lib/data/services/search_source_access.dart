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
      extension != null && !ExtensionUtils.internalPackage(extension.package) && (!extension.nsfw || adultAllowed);

  static bool canOpen(String package, {bool requireAvailable = false}) {
    final runtime = ExtensionUtils.runtimes[package];
    if (runtime == null || requireAvailable && !runtime.isAvailable) return false;
    return allows(runtime.extension, adultAllowed: adultAllowed());
  }
}
