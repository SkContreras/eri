import 'package:jiruhub/views/widgets/messenger.dart' show showPlatformSnackbar;
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/detail_controller.dart';
import 'package:jiruhub/controllers/tracking_page_controller.dart';
import 'package:jiruhub/data/providers/anilist_provider.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/views/dialogs/anilist_binding_dialog.dart';
import 'package:jiruhub/views/dialogs/anilist_tracking_dialog.dart';
import 'package:jiruhub/views/widgets/platform_widget.dart';
import 'package:fluent_ui/fluent_ui.dart' as fluent;

class DetailTrackingButton extends StatefulWidget {
  const DetailTrackingButton({
    super.key,
    required this.tag,
  });
  final String? tag;

  @override
  State<DetailTrackingButton> createState() => _DetailTrackingButtonState();
}

class _DetailTrackingButtonState extends State<DetailTrackingButton> {
  late final c = Get.find<DetailPageController>(tag: widget.tag);
  late final TrackingPageController _tracking = Get.isRegistered<TrackingPageController>()
      ? Get.find<TrackingPageController>()
      : Get.put(TrackingPageController());
  bool _opening = false;
  final anlistExtensionMap = <ExtensionType, AnilistType>{
    ExtensionType.bangumi: AnilistType.anime,
    ExtensionType.manga: AnilistType.manga,
  };

  Future<void> _showTrackingDialog() async {
    if (_opening || !c.sourceAvailable || c.detail == null) return;
    if (c.releaseNeedsConfirmation) {
      showPlatformSnackbar(context: context, content: 'detail.unconfirmed-season'.i18n);
      return;
    }
    final type = anlistExtensionMap[c.extension?.type];
    if (type == null) return;
    _opening = true;
    try {
      await _track(type);
    } finally {
      _opening = false;
    }
  }

  Future<void> _track(AnilistType anilistType) async {
    if (c.trackingMediaId.isEmpty) {
      final title = c.detail!.title;
      final Object? data;
      if (Platform.isAndroid) {
        data = await Get.to<Object?>(
          () => AnilistBindingDialog(
            title: title,
            type: anilistType,
          ),
        );
      } else {
        data = await fluent.showDialog<Object?>(
          context: currentContext,
          builder: (context) => AnilistBindingDialog(
            title: title,
            type: anilistType,
          ),
        );
      }
      if (!mounted || !c.sourceAvailable || data is! Map) return;
      final id = int.tryParse(data['id'].toString());
      if (id == null || id <= 0) return;
      c.aniListID.value = id.toString();
      try {
        await c.saveAniListIds();
      } catch (_) {
        if (mounted && c.aniListID.value == id.toString()) {
          c.aniListID.value = '';
          showPlatformSnackbar(context: context, content: 'settings.save-failed'.i18n);
        }
        return;
      }
    }

    final mediaId = c.trackingMediaId;
    if (!mounted || !c.sourceAvailable || (int.tryParse(mediaId) ?? 0) <= 0) {
      return;
    }

    if (Platform.isAndroid) {
      await showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        constraints: const BoxConstraints(maxWidth: 640),
        builder: (context) => AnilistTrackingDialog(
          anilistType: anilistType,
          mediaId: mediaId,
          controller: c,
        ),
      );
      return;
    }

    await fluent.showDialog<void>(
      context: context,
      builder: (context) => AnilistTrackingDialog(
        anilistType: anilistType,
        mediaId: mediaId,
        controller: c,
      ),
    );
  }

  Widget _buildAndroid(BuildContext context) {
    return _buildShow(
      IconButton(
        onPressed: () {
          _showTrackingDialog();
        },
        icon: const Icon(Icons.sync),
      ),
    );
  }

  Widget _buildDeskltop(BuildContext context) {
    return _buildShow(
      fluent.Button(
        child: Padding(
          padding:
              const EdgeInsets.only(left: 10, right: 10, top: 5, bottom: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('detail.tracking'.i18n),
              const SizedBox(width: 8),
              const Icon(fluent.FluentIcons.sync)
            ],
          ),
        ),
        onPressed: () {
          _showTrackingDialog();
        },
      ),
    );
  }

  Widget _buildShow(Widget widget) {
    if (!anlistExtensionMap.containsKey(c.extension?.type)) {
      return const SizedBox.shrink();
    }
    final tracking = _tracking;
    return Obx(() => tracking.anilistIsLogin.value ? widget : const SizedBox.shrink());
  }

  @override
  Widget build(BuildContext context) {
    return PlatformBuildWidget(
      androidBuilder: _buildAndroid,
      desktopBuilder: _buildDeskltop,
    );
  }
}
