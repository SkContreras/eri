import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/history.dart';
import 'package:jiruhub/data/services/history_shelf.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/data/services/history_playback.dart';
import 'package:jiruhub/data/services/home_playback_history.dart';
import 'package:jiruhub/views/widgets/home/home_section_header.dart';
import 'home_media_poster.dart';
import 'home_collapsed_rows.dart';
import 'history_rows.dart';
import 'watching_history.dart';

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
    with HomeCatalogRowsState<ContinueWatching>, HistoryRowsState<ContinueWatching> {
  @override
  List<History> get histories => widget.histories;
  List<HistoryEntry> _cards = const [];
  final _rows = HomeCollapsedRows<History>();
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  void refreshRows({bool force = false}) {
    final rows = histories.where((h) => h.type == ExtensionType.bangumi).toList();
    if (_rows.changed(
      rows,
      signature: (h) => (h.id, h.package, h.url, h.type, h.title, h.cover,
        h.date, h.episodeGroupId, h.episodeId, h.episodeTitle,
        h.progress, h.totalProgress,
        h is RestoredPlaybackHistory ? h.episodeUrl : null,
        h is RestoredPlaybackHistory ? h.timeline?.scope : null),
      force: force,
    )) {
      _cards = HistoryEntry.select(groupHistory(rows));
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _cards;
    final onRate = widget.onRate;
    if (items.isEmpty) return const SizedBox.shrink();
    final pc = Get.find<PaletteController>();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Obx(() => HomeSectionHeader(label:'TU SESIÓN',title:'Continuar viendo',
        accent:pc.palette.value.accent,
        onMore: () => openWatchingHistory(context, widget.histories),
      )),
      const SizedBox(height:14),
      HomePosterRail(key:const ValueKey('continue-watching-rail'),
        itemCount:items.length,progress:true,controller:_scroll,navigation:true,
        itemBuilder:(context,index)=>_ContinueCard(entry:items[index],onRate:onRate)),
    ]);
  }
}

class _ContinueCard extends StatelessWidget {
  const _ContinueCard({required this.entry,this.onRate});
  final HistoryEntry entry;
  final ValueChanged<History>? onRate;

  @override
  Widget build(BuildContext context) {
    final h=entry.history;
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
      title:entry.title,subtitle:episodeLabel,cover:entry.cover,storedArtwork:true,
      progress:fraction,progressLabel:fraction==null ? label : '${(fraction*100).round()}% · $label',
      onRate:onRate==null ? null : ()=>onRate!(h),
      onTap:()=>resumeHistory(context, h)),
      const Positioned(top:10,left:10,child:IgnorePointer(child:DecoratedBox(
        decoration:BoxDecoration(color:Color(0xCC171A2D),shape:BoxShape.circle),
        child:Padding(padding:EdgeInsets.all(6),child:Icon(Icons.play_arrow_rounded,
          size:24,color:Colors.white))))),
    ]);
  }
}
