import 'package:flutter/material.dart';
import 'package:jiruhub/models/featured.dart';
import 'home_media_poster.dart';

class AnimeCatalogRail extends StatefulWidget {
  const AnimeCatalogRail({super.key,required this.title,required this.subtitle,
    required this.items,required this.onOpen,this.headerAction});
  final Widget? headerAction;
  final String title,subtitle;
  final List<Featured> items;
  final ValueChanged<Featured> onOpen;
  @override
  State<AnimeCatalogRail> createState()=>_AnimeCatalogRailState();
}
class _AnimeCatalogRailState extends State<AnimeCatalogRail> {
  final _scroll=ScrollController();
  @override
  void dispose(){_scroll.dispose();super.dispose();}
  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return widget.headerAction ?? const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    final heading = Text(widget.title, style: TextStyle(
      fontSize: 21, color: colors.onSurface, fontWeight: FontWeight.w700));
    return Padding(padding:const EdgeInsets.only(top:24),child:Column(
      crossAxisAlignment:CrossAxisAlignment.start,children:[
        if (widget.headerAction == null) heading else Wrap(
          spacing: 12, crossAxisAlignment: WrapCrossAlignment.center,
          children: [heading, widget.headerAction!]),
        Text(widget.subtitle,style:TextStyle(color:colors.onSurfaceVariant)),
        const SizedBox(height:10),
        HomePosterRail(controller:_scroll,navigation:true,itemCount:widget.items.length,
          itemBuilder:(context,index){
            final item=widget.items[index];
            return HomeMediaPoster(key:ValueKey((item.identity,item.cover)),
              title:item.title,subtitle:item.meta.firstOrNull??'',cover:item.cover,
              headers:item.coverHeaders,
              onTap:()=>widget.onOpen(item));
          }),
      ],
    ));
  }
}
