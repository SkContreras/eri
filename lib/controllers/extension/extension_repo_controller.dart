import 'package:jiruhub/utils/extension.dart';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:jiruhub/utils/settings_validation.dart';

import 'package:get/get.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/request.dart';

class ExtensionRepoPageController extends GetxController {
  List<Map<String, String>> extensions = [];

  final isLoading = false.obs;
  CancelToken? _request;
  int _generation=0;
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

  Future<void> onRefresh() async {
    final generation=++_generation;
    _request?.cancel();
    final token=CancelToken();_request=token;
    bool current()=>!isClosed&&generation==_generation&&!token.isCancelled;
    isLoading.value = true;
    isError.value = false;

    try {
      final raw=JiruHubStorage.getSetting(SettingKey.jiruhubRepoUrl);
      final base=raw is String?SettingsValidation.repository(raw):null;
      if(base==null)throw const FormatException('Invalid repository URL');
      final res=await dio.get<String>('$base/index.json',cancelToken:token);
      if(!current())return;
      final Object? index = jsonDecode(res.data!);
      if (index is! List<Object?>) throw const FormatException('Invalid extension repository index');
      final allowAdult = JiruHubStorage.getSetting(SettingKey.enableNSFW) == true;
      extensions = [
        for (final row in index.whereType<Map<String, Object?>>())
          if (!ExtensionUtils.internalPackage(row['package']?.toString() ?? '') &&
              (allowAdult || (row['nsfw'] != true && row['nsfw'] != 'true')))
            {
              for (final field in row.entries)
                if (field.value case final String value) field.key: value,
              if (row['nsfw'] is bool) 'nsfw': row['nsfw'].toString(),
            },
      ];
    } catch (_) {
      if(current()){extensions=[];isError.value=true;}
    } finally {
      if(current())isLoading.value=false;
    }
  }
  @override
  void onClose(){++_generation;_request?.cancel();super.onClose();}
}
