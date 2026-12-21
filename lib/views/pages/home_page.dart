import 'package:jiruhub/views/tv/tv_home.dart';
import 'package:flutter/material.dart';
import 'package:jiruhub/edition.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'package:jiruhub/views/widgets/home/home_media_poster.dart';
import 'package:get/get.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/controllers/home_controller.dart';
import 'package:jiruhub/views/widgets/home/continue_watching.dart';
import 'package:jiruhub/views/widgets/home/home_recent.dart';
import 'package:jiruhub/views/widgets/home/streaming_home.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/views/widgets/platform_widget.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late HomePageController c;

  @override
  void initState() {
    c = Get.put(HomePageController());
    super.initState();
  }

  Widget _buildContent() {
    return Obx(
      () {
        if (c.resents.isEmpty) {
          return Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Text(
                  "（＞人＜；）",
                  style: TextStyle(
                    fontSize: 50,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  "home.no-record".i18n,
                ),
              ],
            ),
          );
        }

        return SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (c.resents.any((h) => h.type == ExtensionType.bangumi)) ...[
                  ContinueWatching(histories: c.resents.toList()),
                  const SizedBox(height: 16),
                ],
                if (c.resents.any((h) => h.type != ExtensionType.bangumi)) ...[
                  HomeRecent(
                    data: c.resents.where((h) => h.type != ExtensionType.bangumi).toList(),
                  ),
                  const SizedBox(height: 16),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildAndroidHome(BuildContext context) {
    if (isTvEdition) return TvHome(library:c);
    return Scaffold(
      appBar: AppBar(
        title: Text("common.home".i18n),
      ),
      body: _buildContent(),
    );
  }

  Widget _buildDesktopHome(BuildContext context) {
    return const StreamingHome();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable:JiruHubStorage.settings.listenable(keys:[
        SettingKey.homePerformanceProfile,SettingKey.homeAnimations]),
      child:PlatformBuildWidget(androidBuilder:_buildAndroidHome,
        desktopBuilder:_buildDesktopHome),
      builder:(context,box,child)=>HomePosterScope(
        profile:HomePerformanceProfile.parse(box.get(SettingKey.homePerformanceProfile)),
        animations:box.get(SettingKey.homeAnimations)!=false,child:child!),
    );
  }
}
