import 'package:flutter/material.dart';
import 'package:jiruhub/models/history.dart';
import 'package:jiruhub/views/widgets/home/home_resent_card.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'home_media_poster.dart';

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
      Text('home.continue-watching'.i18n,
        style:const TextStyle(fontSize:20,fontWeight:FontWeight.bold)),
      const SizedBox(height:10),
      HomePosterRail(controller:_scroll,navigation:true,itemCount:widget.data.length,
        itemBuilder:(context,index){
          final h=widget.data[index];
          return HomeRecentCard(key:ValueKey((h.package,h.url)),history:h);
        }),
    ]);
}
