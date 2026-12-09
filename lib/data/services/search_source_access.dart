import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

/// Recheck the current permission at both query and navigation boundaries.
class SearchSourceAccess {
  static bool adultAllowed() =>
      JiruHubStorage.getSetting(SettingKey.enableNSFW) == true;

  static bool allows(Extension? extension, {required bool adultAllowed}) =>
      extension != null && (!extension.nsfw || adultAllowed);

  static bool canOpen(String package) =>
      allows(ExtensionUtils.runtimes[package]?.extension,
        adultAllowed: adultAllowed());
}
