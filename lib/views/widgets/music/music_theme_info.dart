import 'package:flutter/material.dart';
import 'package:jiruhub/data/providers/music_catalog.dart';
import 'package:jiruhub/models/anime_theme.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'music_track_card.dart';

class MusicThemeInfo extends StatelessWidget {
  const MusicThemeInfo({super.key, required this.theme, required this.es, required this.accent,
    required this.open, required this.browse,required this.search,required this.season,
    required this.enabled, this.duration, this.source, this.heading=true});
  final AnimeTheme theme;
  final bool es,enabled,heading;
  final Color accent;
  final ValueChanged<String> open,search;
  final ValueChanged<MusicEntity> browse;
  final ValueChanged<MusicSeason> season;
  final String? duration,source;
  String t(String a,String b)=>es?a:b;

  Widget _field(String label, List<Widget> values) => Padding(
    padding:const EdgeInsets.only(bottom:12),
    child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text(label,style:const TextStyle(color:Color(0xffa4b8c7),fontSize:12)),
      const SizedBox(height:3),
      Wrap(spacing:5,runSpacing:5,children:values),
    ]));
  Widget _link(String value,VoidCallback onTap,{String? secondary}) => Material(
    borderRadius:BorderRadius.circular(9),color:accent.withValues(alpha:.085),
    child:InkWell(borderRadius:BorderRadius.circular(9),onTap:enabled?onTap:null,
      child:Padding(padding:const EdgeInsets.symmetric(horizontal:9,vertical:6),
        child:Row(mainAxisSize:MainAxisSize.min,children:[
          Flexible(child:Text(secondary==null?value:'$value · $secondary',maxLines:2,
            overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white,fontWeight:FontWeight.w600,fontSize:13))),
          if(enabled)...[const SizedBox(width:6), Icon(Icons.arrow_forward_rounded,color:accent,size:14)],
        ]))));
  Widget _external(IconData icon,String label,String url)=>TextButton.icon(
    onPressed:()=>open(url),icon:Icon(icon,size:17),label:Text(label),
    style:TextButton.styleFrom(foregroundColor:accent,alignment:Alignment.centerLeft));
  @override
  Widget build(BuildContext context) {
    final title=theme.displayAnimeTitle;
    final work=theme.anime;
    final year=theme.animeYear,part=theme.season;
    final kind=switch(theme.type) {
      'OP'=>'Opening','ED'=>'Ending','IN'=>t('Canción insertada','Insert song'),_=>null,
    };
    return ListView(key:const ValueKey('music-track-details'),
      padding:const EdgeInsets.fromLTRB(16,14,14,14),
      children:[
        if(heading)...[
          Row(children:[Icon(Icons.info_outline_rounded,size:20,color:accent),
            const SizedBox(width:8),
            Expanded(child:Text(t('Información del tema','Track information'),
              style:const TextStyle(fontSize:16,fontWeight:FontWeight.w700)))]),
          const SizedBox(height:15),
        ] else ...[
          Text(theme.title,style:const TextStyle(fontSize:18,fontWeight:FontWeight.w700)),
          const SizedBox(height:12),
        ],
        if(title!=null)_field('Anime',[
          _link(title,()=>work==null?search(title):browse(work)),
        ]),
        if(theme.artists.isNotEmpty||theme.artistLinks.isNotEmpty)
          _field(t('Artista','Artist'),[
            for(final link in theme.artistLinks)_link(link.name,()=>browse(link),secondary:link.subtitle),
            for(final name in theme.artists)
              if(!theme.artistLinks.any((e)=>e.name==name))_link(name,()=>search(name)),
          ]),
        for(final group in [theme.studios,theme.series])
          if(group.isNotEmpty)_field(musicLinkLabel(group.first.type,es),[
            for(final link in group)_link(link.name,()=>browse(link)),
          ]),
        if(year!=null && part!=null)_field(t('Temporada','Season'),[
          _link('${musicSeasonName(part,es)} $year',()=>season((year:year,season:part))),
        ])else if(year!=null)_field('music.anime-year'.i18n,[Text('$year')]),
        Wrap(spacing:22,runSpacing:2,children:[
          _field(t('Tipo','Type'),[Text([theme.slug,if(kind!=null)kind].join(' · '))]),
          if(theme.episodes!=null)_field('detail.music-episodes'.i18n,[Text(theme.episodes!)]),
          if(duration!=null)_field('music.duration'.i18n,[Text(duration!)]),
          if(source!=null)_field('music.playback-source'.i18n,[Text(source!)]),
        ]),
        const Divider(color:Colors.white12),
        if(AnimeTheme.trustedMediaUri(theme.pageUrl) case final url?)
          _external(Icons.open_in_new,'AnimeThemes.moe',url.toString()),
        _external(Icons.smart_display_outlined,'music.youtube-search'.i18n,theme.youtubeSearchUrl),
        _external(Icons.graphic_eq,theme.spotifyResourceUrl==null?'music.spotify-search'.i18n:'Spotify',theme.spotifyUrl),
      ]);
  }
}
