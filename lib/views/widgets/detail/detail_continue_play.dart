import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:flutter_i18n/flutter_i18n.dart';
import 'package:get/get.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/controllers/detail_controller.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/views/widgets/detail/anime_detail_view.dart' show DetailEpisodeLayout;
import 'package:jiruhub/views/widgets/platform_widget.dart';

class DetailContinuePlay extends StatefulWidget {
  const DetailContinuePlay({
    super.key,
    this.tag,
  });
  final String? tag;

  @override
  State<DetailContinuePlay> createState() => _DetailContinuePlayState();
}

class _DetailContinuePlayState extends State<DetailContinuePlay> {
  late DetailPageController c = Get.find<DetailPageController>(tag: widget.tag);

  Widget _buildAndroid(BuildContext context) {
    return Obx(() {
      final anime = c.type == ExtensionType.bangumi;
      final groups = c.detail?.episodes ?? const <ExtensionEpisodeGroup>[];
      final selected = c.selectEpGroup.value;
      final saved = DetailEpisodeLayout.resume(groups, c.history.value);
      final resume = saved != null && (!anime || saved.group == selected) &&
          groups[saved.group].urls[saved.index].name.isNotEmpty;
      final ({int group, int index})? target;
      if (c.isLoading.value) {
        target = null;
      } else if (resume) {
        target = saved;
      } else if (anime) {
        target = DetailEpisodeLayout.first(groups, selected);
      } else {
        target = groups.isNotEmpty && groups.first.urls.isNotEmpty
            ? (group: 0, index: 0)
            : null;
      }

      final String label;
      if (target == null) {
        label = (anime ? 'video.no-episodes' : 'reader.no-chapters').i18n;
      } else if (resume) {
        label = FlutterI18n.translate(
          context,
          'detail.continue-watching',
          translationParams: {'episode': groups[target.group].urls[target.index].name},
        );
      } else {
        label = (anime ? 'video.watch-now' : 'reader.read-now').i18n;
      }
      return FilledButton.icon(
        onPressed: target == null
            ? null
            : () => c.goWatch(
                context,
                groups[target.group].urls,
                target.index,
                target.group,
              ),
        icon: const Icon(Icons.play_arrow),
        label: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis),
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
      );
    });
  }

  Widget _buildDesktop(BuildContext context) {
    return Obx(() {
      final history = c.history.value;
      final groups = c.detail?.episodes ?? const <ExtensionEpisodeGroup>[];
      final saved = DetailEpisodeLayout.resume(groups, history);
      if (history != null && history.episodeTitle.isNotEmpty && saved != null) {
        return fluent.FilledButton(
          onPressed: () {
            c.goWatch(
              context,
              groups[saved.group].urls,
              saved.index,
              saved.group,
            );
          },
          child: Row(
            children: [
              const Icon(fluent.FluentIcons.play),
              const SizedBox(width: 5),
              Container(
                constraints: const BoxConstraints(
                  maxWidth: 150,
                ),
                child: Text(
                  FlutterI18n.translate(
                    context,
                    'detail.continue-watching',
                    translationParams: {
                      'episode': history.episodeTitle,
                    },
                  ),
                  maxLines: 1,
                ),
              )
            ],
          ),
        );
      }
      return const SizedBox.shrink();
    });
  }

  @override
  Widget build(BuildContext context) {
    return PlatformBuildWidget(
      androidBuilder: _buildAndroid,
      desktopBuilder: _buildDesktop,
    );
  }
}
