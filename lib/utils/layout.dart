import 'package:flutter/material.dart';
import 'package:jiruhub/router/router.dart';

class LayoutUtils {

  // 获取当前宽度
  static double get width {
    return MediaQuery.of(currentContext).size.width;
  }

  // 获取当前高度
  static double get height {
    return MediaQuery.of(currentContext).size.height;
  }

  // 是否是平板
  static bool get isTablet {
    return width > 800;
  }
}
