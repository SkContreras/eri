import 'package:get/get.dart';
import 'package:jiruhub/models/extension_setting.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/log.dart';

class ExtensionSettingsPageController extends GetxController {
  ExtensionSettingsPageController(this.package);
  final String package;

  final Rx<Extension?> extension = Rx(null);

  final List<ExtensionSetting> settings = <ExtensionSetting>[].obs;

  @override
  void onInit() {
    onRefresh();
    super.onInit();
  }

  int _generation = 0;

  Future<void> onRefresh() async {
    final generation = ++_generation;
    final selected = ExtensionUtils.installedExtensions[package];
    bool current() => !isClosed && generation == _generation &&
        identical(ExtensionUtils.installedExtensions[package], selected);
    extension.value = selected;
    settings.clear();
    try {
      await ExtensionUtils.runtimes[package]?.ensureReady();
    } catch (error, stack) {
      logger.warning('Unable to initialize extension settings', error, stack);
    }
    if (!current()) return;
    final values = await DatabaseService.getExtensionSettings(package);
    if (current()) settings.assignAll(values);
  }
}
