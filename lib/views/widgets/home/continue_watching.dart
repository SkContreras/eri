import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/history.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'package:jiruhub/data/services/unified_catalog_store.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/data/services/history_playback.dart';
import 'package:jiruhub/data/services/home_playback_history.dart';
import 'package:jiruhub/views/pages/detail_page.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/views/widgets/home/home_section_header.dart';
import 'home_media_poster.dart';
import 'home_collapsed_rows.dart';

/// VideoController stores integer seconds; also accept legacy clock strings.
Duration? parseVideoProgress(String value) {
  final seconds = parseHistorySeconds(value);
  return seconds == null ? null : Duration(seconds: seconds);
}

class ContinueWatching extends StatefulWidget {
  const ContinueWatching({super.key, required this.histories, this.onRate});
  final List<History> histories;
  final ValueChanged<History>? onRate;

  @override
  State<ContinueWatching> createState() => _ContinueWatchingState();
}

class _ContinueWatchingState extends State<ContinueWatching>
    with HomeCatalogRowsState<ContinueWatching> {
  final _rows = HomeCollapsedRows<History>();
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  void refreshRows({bool force = false}) {
    _rows.update(
      widget.histories.where((h) => h.type == ExtensionType.bangumi).toList(),
      signature: (h) => (h.id, h.package, h.url, h.type, h.title, h.cover,
        h.date, h.episodeGroupId, h.episodeId, h.episodeTitle,
        h.progress, h.totalProgress,
        h is RestoredPlaybackHistory ? h.episodeUrl : null,
        h is RestoredPlaybackHistory ? h.timeline?.scope : null),
      project: (rows) {
        final sorted = List<History>.of(rows)
          ..sort((a, b) => b.date.compareTo(a.date));
        final sources = <(String, String)>{};
        return UnifiedCatalogStore.collapse(sorted.where((h) => sources.add((h.package, h.url))),
          type: (h) => h.type, source: (h) => (package: h.package, url: h.url));
      },
      force: force,
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = _rows.items;
    final onRate = widget.onRate;
    if (items.isEmpty) return const SizedBox.shrink();
    final pc = Get.find<PaletteController>();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Obx(() => HomeSectionHeader(label:'TU SESIÓN',title:'Continuar viendo',
        accent:pc.palette.value.accent,onMore:()=>showDialog<void>(
          context:context,builder:(_)=>HomePosterScope.dialog(context,Dialog(child:ConstrainedBox(
            constraints:const BoxConstraints(maxWidth:850,maxHeight:500),
            child:SingleChildScrollView(padding:const EdgeInsets.all(20),
              child:HomePosterRail(
                itemCount:items.length,progress:true,itemBuilder:(context,index)=>
                  _ContinueCard(history:items[index],onRate:onRate))),
          ))),
        ))),
      const SizedBox(height:14),
      HomePosterRail(key:const ValueKey('continue-watching-rail'),
        itemCount:items.length,progress:true,controller:_scroll,navigation:true,
        itemBuilder:(context,index)=>_ContinueCard(history:items[index],onRate:onRate)),
    ]);
  }
}

class _ContinueCard extends StatelessWidget {
  const _ContinueCard({required this.history,this.onRate});
  final History history;
  final ValueChanged<History>? onRate;

  Future<void> _resume(BuildContext context) async {
    final origin = (package: history.package, url: history.url);
    CatalogSourceKey destination() => UnifiedCatalogStore.playableDestination(
      origin.package, origin.url, sameReleaseOnly: true,
    );
    var target = destination();
    ExtensionDetail? originalDetail;
    if (target != origin) {
      try {
        final saved = await DatabaseService.getJiruHubDetail(origin.package, origin.url);
        if (saved != null) {
          originalDetail = ExtensionDetail.fromJson(
            jsonDecode(saved.data) as Map<String, dynamic>,
          );
        }
      } catch (_) {
        // An unavailable cache leaves the exact season open for manual selection.
      }
      if (!context.mounted || ModalRoute.of(context)?.isCurrent == false) return;
      target = destination();
    }
    if (!SearchSourceAccess.canOpen(target.package, requireAvailable: true)) {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(history.title),
          content: Text('home.saved-season-unavailable'.i18n),
          actions: [
            TextButton(onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text('common.close'.i18n)),
          ],
        ),
      );
      return;
    }
    final releaseId = target == origin ? null : UnifiedCatalogStore.releaseFor(
      target.package, target.url,
    );
    final intent = HistoryPlaybackIntent.fromHistory(history, replacement: releaseId == null
        ? null
        : (source: target, releaseId: releaseId, originalDetail: originalDetail));
    if (Platform.isAndroid) {
      Get.to<void>(() => DetailPage(package: target.package, url: target.url,
          historyPlayback: intent));
    } else {
      router.push(Uri(path: '/detail', queryParameters: {
        'url': target.url, 'package': target.package,
      }).toString(), extra: intent);
    }
  }

  @override
  Widget build(BuildContext context) {
    final h=history;
    final canonicalNumber = h is RestoredPlaybackHistory && h.timeline != null
        ? EpisodeOrdinal.fromKey(h.timeline!.key.number)?.label : null;
    final episodeLabel = canonicalNumber == null ? h.episodeTitle
        : '${Localizations.localeOf(context).languageCode == 'es' ? 'Episodio' : 'Episode'} $canonicalNumber';
    final cur=parseVideoProgress(h.progress);
    final total=parseVideoProgress(h.totalProgress);
    final valid=cur!=null && total!=null && total.inSeconds>0;
    final fraction=valid ? (cur.inSeconds/total.inSeconds).clamp(0.0,1.0).toDouble() : null;
    final remaining=valid ? (total.inSeconds-cur.inSeconds).clamp(0,total.inSeconds).toInt() : null;
    final label=remaining==null ? 'Progreso no disponible'
      : remaining==0 ? 'Completado'
      : remaining<60 ? '< 1 min restante'
      : '${(remaining/60).ceil()} min restantes';
    return Stack(fit:StackFit.expand,children:[HomeMediaPoster(key:ValueKey((h.package,h.url)),
      sourcePackage:h.package,sourceUrl:h.url,
      title:h.title,subtitle:episodeLabel,cover:h.cover,storedArtwork:true,
      progress:fraction,progressLabel:fraction==null ? label : '${(fraction*100).round()}% · $label',
      onRate:onRate==null ? null : ()=>onRate!(h),
      onTap:()=>_resume(context)),
      const Positioned(top:10,left:10,child:IgnorePointer(child:DecoratedBox(
        decoration:BoxDecoration(color:Color(0xCC171A2D),shape:BoxShape.circle),
        child:Padding(padding:EdgeInsets.all(6),child:Icon(Icons.play_arrow_rounded,
          size:24,color:Colors.white))))),
    ]);
  }
}
