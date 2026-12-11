import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/history.dart';
import 'package:jiruhub/data/services/unified_catalog_store.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/views/widgets/home/home_section_header.dart';
import 'package:jiruhub/views/widgets/home/home_recent.dart';
import 'home_media_poster.dart';
import 'home_collapsed_rows.dart';

/// VideoController stores integer seconds; also accept legacy clock strings.
Duration? parseVideoProgress(String value) {
  final text = value.trim();
  if (text.isEmpty) return null;
  final seconds = int.tryParse(text);
  if (seconds != null) {
    return seconds < 0 ? null : Duration(seconds: seconds);
  }
  final parts = text.split(':').map(int.tryParse).toList();
  if (parts.length < 2 || parts.length > 3 || parts.any((v) => v == null || v < 0)) {
    return null;
  }
  if (parts.skip(1).any((v) => v! >= 60)) return null;
  return Duration(seconds: parts.fold<int>(0, (a, v) => a * 60 + v!));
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

  @override
  void refreshRows({bool force = false}) {
    _rows.update(
      widget.histories.where((h) => h.type == ExtensionType.bangumi).toList(),
      signature: (h) => (h.id, h.package, h.url, h.type, h.title, h.cover,
        h.date, h.episodeGroupId, h.episodeId, h.episodeTitle,
        h.progress, h.totalProgress),
      project: (rows) {
        final sorted = List<History>.of(rows)
          ..sort((a, b) => b.date.compareTo(a.date));
        return UnifiedCatalogStore.collapse(sorted,
          type: (h) => h.type, source: (h) => (package: h.package, url: h.url));
      },
      force: force,
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = _rows.items;
    final visible = items.take(3).toList();
    final onRate = widget.onRate;
    if (visible.isEmpty) return const SizedBox.shrink();
    final pc = Get.find<PaletteController>();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Obx(() => HomeSectionHeader(label:'TU SESIÓN',title:'Continuar viendo',
        accent:pc.palette.value.accent,onMore:()=>showDialog<void>(
          context:context,builder:(_)=>HomePosterScope.dialog(context,Dialog(child:ConstrainedBox(
            constraints:const BoxConstraints(maxWidth:850,maxHeight:500),
            child:SingleChildScrollView(padding:const EdgeInsets.all(20),
              child:onRate == null ? HomeRecent(data:items) : HomePosterRail(
                itemCount:items.length,progress:true,itemBuilder:(context,index)=>
                  _ContinueCard(history:items[index],onRate:onRate))),
          ))),
        ))),
      const SizedBox(height:14),
      HomePosterRail(itemCount:visible.length,progress:true,
        itemBuilder:(context,index)=>_ContinueCard(history:visible[index],onRate:onRate)),
    ]);
  }
}

class _ContinueCard extends StatelessWidget {
  const _ContinueCard({required this.history,this.onRate});
  final History history;
  final ValueChanged<History>? onRate;

  @override
  Widget build(BuildContext context) {
    final h=history;
    final target=UnifiedCatalogStore.playableDestination(h.package,h.url);
    final cur=parseVideoProgress(h.progress);
    final total=parseVideoProgress(h.totalProgress);
    final valid=cur!=null && total!=null && total.inSeconds>0;
    final fraction=valid ? (cur!.inSeconds/total!.inSeconds).clamp(0.0,1.0).toDouble() : null;
    final remaining=valid ? (total!.inSeconds-cur!.inSeconds).clamp(0,total.inSeconds).toInt() : null;
    final label=remaining==null ? 'Progreso no disponible'
      : remaining==0 ? 'Completado'
      : remaining<60 ? '< 1 min restante'
      : '${(remaining/60).ceil()} min restantes';
    return HomeMediaPoster(key:ValueKey((h.package,h.url)),
      title:h.title,subtitle:h.episodeTitle,cover:h.cover,storedArtwork:true,
      progress:fraction,progressLabel:fraction==null ? label : '${(fraction*100).round()}% · $label',
      onRate:onRate==null ? null : ()=>onRate!(h),
      onTap:()=>router.push(Uri(path:'/detail',queryParameters:{
        'url':target.url,'package':target.package,
      }).toString()));
  }
}
