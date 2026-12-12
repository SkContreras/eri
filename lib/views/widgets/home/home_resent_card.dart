import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:flutter_i18n/flutter_i18n.dart';
import 'package:get/get.dart';
import 'package:jiruhub/models/history.dart';
import 'package:jiruhub/views/pages/detail_page.dart';
import 'package:jiruhub/controllers/home_controller.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/utils/extension.dart';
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
  int _updateRevision = 0;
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

  Future<void> _getUpdate() async {
    final revision = ++_updateRevision;
    final history = widget.history;
    final runtime = ExtensionUtils.runtimes[history.package];
    if (runtime == null) return;
    try {
      final update = await runtime.checkUpdate(history.url);
      if (mounted && revision == _updateRevision &&
          identical(runtime, ExtensionUtils.runtimes[history.package])) {
        setState(() => _update = update);
      }
    } catch (_) {
      // Update lookup is optional; history remains accessible.
    }
  }

  Future<void> _delete(History history) async {
    await DatabaseService.deleteHistoryByPackageAndUrl(
      history.package,
      history.url,
    );
    if (Get.isRegistered<HomePageController>()) {
      await Get.find<HomePageController>().refreshHistory();
    }
  }

  Future<void> _deleteAll() async {
    await DatabaseService.deleteAllHistory();
    if (Get.isRegistered<HomePageController>()) {
      await Get.find<HomePageController>().refreshHistory();
    }
  }

  Widget _buildWidget() {
    final h=widget.history;
    final watched=FlutterI18n.translate(context,"home.watched",
      translationParams:{"ep":h.episodeTitle});
    return HomeMediaPoster(title:h.title,subtitle:watched,cover:h.cover,
      sourcePackage:h.package,sourceUrl:h.url,
      storedArtwork:true,progressLabel:_update.isEmpty ? null : _update,
      onTap: () => DetailPage.open(context, package: h.package, url: h.url));
  }

  Widget _buildAndroid(BuildContext context) {
    return GestureDetector(
      onLongPress: () {
        final history = widget.history;
        showModalBottomSheet<void>(
          context: context,
          builder: (context) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  title: Text('common.delete'.i18n),
                  onTap: () {
                    _delete(history);
                    Navigator.of(context).pop();
                  },
                ),
                ListTile(
                  title: Text('common.delete-all'.i18n),
                  onTap: () {
                    _deleteAll();
                    Navigator.of(context).pop();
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
        final history = widget.history;
        contextController.showFlyout<void>(
          barrierColor: Colors.black.withValues(alpha: 0.1),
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
                        _delete(history);
                        Navigator.of(context).pop();
                      },
                    ),
                    fluent.CommandBarButton(
                      label: Text('common.delete-all'.i18n),
                      onPressed: () {
                        _deleteAll();
                        Navigator.of(context).pop();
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
