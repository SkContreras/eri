import 'dart:io';

import 'package:get/get.dart';
import 'package:jiruhub/router/router.dart';

class RouterUtils {
  static void pop() {
    if (Platform.isAndroid) {
      return Get.back<void>();
    }
    return router.pop();
  }
}
