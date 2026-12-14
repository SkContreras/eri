import 'package:flutter/material.dart';
import 'package:jiruhub/models/history.dart';
import 'package:jiruhub/views/widgets/home/home_resent_card.dart';
import 'home_media_poster.dart';
import 'home_section_header.dart';
import 'watching_history.dart';

class HomeRecent extends StatefulWidget {
  const HomeRecent({super.key,required this.data});
  final List<History> data;
  @override
  State<HomeRecent> createState()=>_HomeRecentState();
}
class _HomeRecentState extends State<HomeRecent> {
  final _scroll=ScrollController();
  @override
  void dispose(){_scroll.dispose();super.dispose();}
  @override
  Widget build(BuildContext context)=>Column(
    crossAxisAlignment:CrossAxisAlignment.start,children:[
      HomeSectionHeader(
        label: Localizations.localeOf(context).languageCode == 'es' ? 'LECTURA' : 'READING',
        title: Localizations.localeOf(context).languageCode == 'es'
            ? 'Continuar leyendo' : 'Continue reading',
        accent: Theme.of(context).colorScheme.primary,
        onMore: () => openWatchingHistory(context, widget.data)),
      const SizedBox(height:10),
      HomePosterRail(controller:_scroll,navigation:true,itemCount:widget.data.length,
        itemBuilder:(context,index){
          final h=widget.data[index];
          return HomeRecentCard(key:ValueKey((h.package,h.url)),history:h);
        }),
    ]);
}
