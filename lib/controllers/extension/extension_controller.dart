import 'package:get/get.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/models/extension.dart';

class ExtensionPageController extends GetxController {
  final extensions = <String, Extension>{}.obs;
  RxMap<String, String> errors = <String, String>{}.obs;
  RxBool isInstallloading = false.obs;
  bool needRefresh = true;
  bool isPageOpen = false;

  @override
  void onInit() {
    onRefresh();
    super.onInit();
  }

  onRefresh() async {
    extensions.assignAll(Map.of(ExtensionUtils.installedExtensions)
      ..removeWhere((key, value) => ExtensionUtils.internalPackage(value.package)));
    errors.assignAll(Map.of(ExtensionUtils.extensionErrorMap));
  }

  callRefresh() {
    if (isPageOpen) {
      onRefresh();
    } else {
      needRefresh = true;
    }
  }
}
