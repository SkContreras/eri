import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:flutter_i18n/flutter_i18n.dart';
import 'package:get/get.dart';
import 'package:jiruhub/models/history.dart';
import 'package:jiruhub/views/pages/detail_page.dart';
import 'package:jiruhub/controllers/home_controller.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/views/widgets/platform_widget.dart';
import 'home_media_poster.dart';

class HomeRecentCard extends StatefulWidget {
  const HomeRecentCard({
    super.key,
    required this.history,
  });
  final History history;

  @override
  State<HomeRecentCard> createState() => _HomeRecentCardState();
}

class _HomeRecentCardState extends State<HomeRecentCard> {
  late ExtensionService? _runtime;
  String _update = "";
  final contextController = fluent.FlyoutController();
  final contextAttachKey = GlobalKey();
  @override
  void initState() {
    super.initState();
    _getUpdate();
  }

  @override
  void didUpdateWidget(covariant HomeRecentCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.history.package != widget.history.package ||
        oldWidget.history.url != widget.history.url) {
      _update = '';
      _getUpdate();
    }
  }

  @override
  void dispose() {
    contextController.dispose();
    super.dispose();
  }

  _getUpdate() async {
    _runtime = ExtensionUtils.runtimes[widget.history.package];
    if (_runtime == null) {
      return;
    }
    final history = widget.history;
    try {
      final update = await _runtime!.checkUpdate(history.url);
      if (mounted && widget.history.package == history.package &&
          widget.history.url == history.url) setState(() => _update = update);
    } catch (_) {
      // Update lookup is optional; history remains accessible.
    }
  }

  _delete() async {
    await DatabaseService.deleteHistoryByPackageAndUrl(
      widget.history.package,
      widget.history.url,
    );
    Get.find<HomePageController>().refreshHistory();
  }

  _delectAll() async {
    await DatabaseService.deleteAllHistory();
    Get.find<HomePageController>().refreshHistory();
  }

  Widget _buildWidget() {
    final h=widget.history;
    final watched=FlutterI18n.translate(context,"home.watched",
      translationParams:{"ep":h.episodeTitle});
    return HomeMediaPoster(title:h.title,subtitle:watched,cover:h.cover,
      sourcePackage:h.package,sourceUrl:h.url,
      storedArtwork:true,progressLabel:_update.isEmpty ? null : _update,
      onTap:(){
        if(Platform.isAndroid){
          Get.to(DetailPage(url:h.url,package:h.package));
        } else {
          router.push(Uri(path:'/detail',queryParameters:{
            'url':h.url,'package':h.package,
          }).toString());
        }
      });
  }

  Widget _buildAndroid(BuildContext context) {
    return GestureDetector(
      onLongPress: () {
        showModalBottomSheet(
          context: context,
          builder: (context) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  title: Text('common.delete'.i18n),
                  onTap: () {
                    _delete();
                    Get.back();
                  },
                ),
                ListTile(
                  title: Text('common.delete-all'.i18n),
                  onTap: () {
                    _delectAll();
                    Get.back();
                  },
                ),
              ],
            );
          },
        );
      },
      child: _buildWidget(),
    );
  }

  Widget _buildDesktop(BuildContext context) {
    return GestureDetector(
      onSecondaryTapUp: (d) {
        final targetContext = contextAttachKey.currentContext;
        if (targetContext == null) return;
        final box = targetContext.findRenderObject() as RenderBox;
        final position = box.localToGlobal(
          d.localPosition,
          ancestor: Navigator.of(context).context.findRenderObject(),
        );
        contextController.showFlyout(
          barrierColor: Colors.black.withOpacity(0.1),
          position: position,
          builder: (context) {
            return fluent.FlyoutContent(
              child: SizedBox(
                width: 200,
                child: fluent.CommandBar(
                  primaryItems: [
                    fluent.CommandBarButton(
                      label: Text('common.delete'.i18n),
                      onPressed: () {
                        _delete();
                        router.pop();
                      },
                    ),
                    fluent.CommandBarButton(
                      label: Text('common.delete-all'.i18n),
                      onPressed: () {
                        _delectAll();
                        router.pop();
                      },
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
      child: fluent.FlyoutTarget(
        key: contextAttachKey,
        controller: contextController,
        child: _buildWidget(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PlatformBuildWidget(
      androidBuilder: _buildAndroid,
      desktopBuilder: _buildDesktop,
    );
  }
}
