import 'package:jiruhub/views/tv/tv_home.dart';
import 'package:flutter/material.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/views/widgets/home/first_source.dart';
import 'package:jiruhub/views/widgets/home/eri_start.dart';
import 'package:jiruhub/views/widgets/shell/eri_guide.dart';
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
    return Obx(() {
      if (c.resents.isEmpty) {
        return ValueListenableBuilder(
          valueListenable: ExtensionUtils.runtimeChanges,
          builder: (context, _, _) {
            final ready = ExtensionUtils.runtimes.values.any(
              (source) =>
                  !source.extension.nsfw ||
                  JiruHubStorage.getSetting(SettingKey.enableNSFW) == true,
            );
            return SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: EriStart(
                desktop: false,
                hasSources: ready,
                onStart: () {
                  if (ready) {
                    openEriPage(context, '/search');
                  } else {
                    chooseFirstSource(context);
                  }
                },
                onHelp: (topic) => showEriGuide(context, topic: topic),
              ),
            );
          },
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
                  data: c.resents
                      .where((h) => h.type != ExtensionType.bangumi)
                      .toList(),
                ),
                const SizedBox(height: 16),
              ],
            ],
          ),
        ),
      );
    });
  }

  Widget _buildAndroidHome(BuildContext context) {
    if (isTvEdition) return TvHome(library:c);
    return Scaffold(
      appBar: AppBar(
        title: Text("common.home".i18n),
        actions: [
          IconButton(
            tooltip: eriSpanish(context) ? 'Guía de Eri' : 'Eri guide',
            icon: const Icon(Icons.help_outline_rounded),
            onPressed: () => showEriGuide(context),
          ),
        ],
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
      valueListenable: JiruHubStorage.settings.listenable(
        keys: [SettingKey.homePerformanceProfile, SettingKey.homeAnimations],
      ),
      child: PlatformBuildWidget(
        androidBuilder: _buildAndroidHome,
        desktopBuilder: _buildDesktopHome,
      ),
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
