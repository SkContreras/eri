import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/models/favorite.dart';
import 'package:jiruhub/data/services/unified_catalog_store.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/views/widgets/home/home_section_header.dart';
import 'home_media_poster.dart';

class MyLibrary extends StatelessWidget {
  const MyLibrary({super.key, required this.favorites});
  final List<Favorite> favorites;

  @override
  Widget build(BuildContext context) {
    final sorted=List<Favorite>.of(favorites)..sort((a,b)=>b.date.compareTo(a.date));
    final items=UnifiedCatalogStore.collapse(sorted,type:(f)=>f.type,source:(f)=>(package:f.package,url:f.url));
    final pc = Get.find<PaletteController>();
    return Obx(() {
      final p = pc.palette.value;
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        HomeSectionHeader(label: 'GUARDADO PARA DESPUÉS', title: 'Mi biblioteca',
          accent: p.accent, onMore: () => router.push('/favorites')),
        const SizedBox(height: 14),
        if (items.isEmpty)
          const Padding(padding: EdgeInsets.symmetric(vertical: 16),
            child: Text('Aún no tienes títulos guardados.',
              style: TextStyle(color: Colors.white60)))
        else
          HomePosterRail(itemCount:items.length,itemBuilder:(context,i){
            final item=items[i];
            final target=UnifiedCatalogStore.playableDestination(item.package,item.url);
            return HomeMediaPoster(key:ValueKey((item.package,item.url)),
              title:item.title,cover:item.cover,storedArtwork:true,
              onTap:()=>router.push(Uri(path:'/detail',queryParameters:{
                'url':target.url,'package':target.package,
              }).toString()));
          }),
      ]);
    });
  }
}
