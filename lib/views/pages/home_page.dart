import 'package:jiruhub/views/tv/tv_home.dart';
import 'package:flutter/material.dart';
import 'package:jiruhub/edition.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'package:jiruhub/views/widgets/home/home_media_poster.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/home_controller.dart';
import 'package:jiruhub/views/widgets/home/streaming_home.dart';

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

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: JiruHubStorage.settings.listenable(
        keys: [SettingKey.homePerformanceProfile, SettingKey.homeAnimations],
      ),
      child: isTvEdition ? TvHome(library: c) : const StreamingHome(),
      builder: (context, box, child) => HomePosterScope(
        profile: HomePerformanceProfile.parse(
          box.get(SettingKey.homePerformanceProfile),
        ),
        animations: box.get(SettingKey.homeAnimations) != false,
        child: child!,
      ),
    );
  }
}
