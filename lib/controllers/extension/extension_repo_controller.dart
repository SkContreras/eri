import 'dart:convert';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:get/get.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/request.dart';

class ExtensionRepoPageController extends GetxController {
  List<Map<String, String>> extensions = [];

  final isLoading = false.obs;
  final isError = false.obs;
  final search = ''.obs;
  final Rx<ExtensionType?> searchType = Rx(null);
  final RxString searchLang = 'all'.obs;

  static const List<String> availableLangs = [
    'all', 'en', 'es', 'zh', 'ja', 'ko', 'hi', 'ru', 'ar', 'id', 'vi', 'tr', 'th', 'it'
  ];

  @override
  void onInit() {
    onRefresh();
    super.onInit();
  }

  onRefresh() async {
    isLoading.value = true;
    isError.value = false;

    try {
      final url = '${JiruHubStorage.getSetting(SettingKey.jiruhubRepoUrl)}/index.json';
      debugPrint('🔍 Extension repo URL: $url');
      final res = await dio.get<String>(url);
      final Object? index = jsonDecode(res.data!);
      if (index is! List<Object?>) throw const FormatException('Invalid extension repository index');
      final allowAdult = JiruHubStorage.getSetting(SettingKey.enableNSFW) == true;
      extensions = [
        for (final row in index.whereType<Map<String, Object?>>())
          if (allowAdult || (row['nsfw'] != true && row['nsfw'] != 'true'))
            {
              for (final field in row.entries)
                if (field.value case final String value) field.key: value,
              if (row['nsfw'] is bool) 'nsfw': row['nsfw'].toString(),
            },
      ];
    } catch (e) {
      isError.value = true;
      debugPrint('❌ Extension repo error: ${e.toString()}');
    } finally {
      isLoading.value = false;
    }
  }
}
