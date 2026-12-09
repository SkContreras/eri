import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/models/extension.dart';

/// Advanced editor: gives the user exact currently discovered source keys
/// and raw indices without sending any mappings or private data externally.
class EpisodeTimelineDialog extends StatefulWidget {
  const EpisodeTimelineDialog({super.key,required this.graph,required this.sources,required this.existing});
  final OfficialAnimeStructure graph;
  final List<CatalogSourceDetail> sources;
  final List<EpisodeTimelineBinding> existing;
  @override
  State<EpisodeTimelineDialog> createState()=>_EpisodeTimelineDialogState();
}
class _EpisodeTimelineDialogState extends State<EpisodeTimelineDialog>{
  late final _input=TextEditingController(text:const JsonEncoder.withIndent('  ').convert(
    widget.existing.map((r)=>r.toJson()).toList()));
  int _source=0,_group=0,_index=0;
  String? _error;
  @override
  void dispose(){_input.dispose();super.dispose();}
  void _template(){
    if(widget.sources.isEmpty)return;
    final source=widget.sources[_source],groups=source.detail.episodes??const <ExtensionEpisodeGroup>[];
    if(groups.isEmpty||groups[_group].urls.isEmpty)return;
    final ep=groups[_group].urls[_index],duration=ep.durationSeconds??0;
    final template={'package':source.package,'version':source.version,'detailUrl':source.url,
      'releaseId':widget.graph.seedId,'episode':'1','canonicalDuration':duration,
      'edition':'unknown','segments':[{'group':_group,'index':_index,'episodeUrl':ep.url,
        'mediaDuration':duration,'start':0,'end':duration,'canonicalStart':0}]};
    try{
      final raw=jsonDecode(_input.text);
      if(raw is! List)throw const FormatException();
      raw.add(template);
      _input.text=const JsonEncoder.withIndent('  ').convert(raw);
      setState(()=>_error=null);
    }catch(_){setState(()=>_error='JSON');}
  }
  @override
  Widget build(BuildContext context){
    final es=Localizations.localeOf(context).languageCode=='es';
    final source=widget.sources.isEmpty?null:widget.sources[_source];
    final groups=source?.detail.episodes??const <ExtensionEpisodeGroup>[];
    final List<ExtensionEpisode> episodes=groups.isEmpty?const <ExtensionEpisode>[]:groups[_group].urls;
    return AlertDialog(title:Text(es?'Intervalos de reproducción':'Playback intervals'),
      scrollable:true,content:SizedBox(width:640,child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(es?'Revisa los segundos reales de cada corte. Los intervalos deben cubrir el episodio canónico completo sin saltos ni solapamientos. Para un archivo doble, crea dos equivalencias con intervalos distintos; para un episodio dividido, añade varios segmentos. No se aceptan tiempos estimados.':
          'Review the exact cut times. Intervals must cover the complete canonical episode without gaps or overlaps. For a double file, create two mappings with disjoint intervals; for a split episode, add multiple segments. Do not estimate times.'),
        const SizedBox(height:8),
        for(final r in widget.graph.releases)Text('AniList ${r.id} · ${r.title} (${r.count??"?"})',maxLines:2),
        if(widget.sources.isNotEmpty)DropdownButton<int>(value:_source,isExpanded:true,
          items:[for(var i=0;i<widget.sources.length;i++)DropdownMenuItem(value:i,child:Text(widget.sources[i].name+' · '+widget.sources[i].detail.title,overflow:TextOverflow.ellipsis))],
          onChanged:(value){if(value!=null)setState((){_source=value;_group=0;_index=0;});}),
        if(groups.isNotEmpty)DropdownButton<int>(value:_group,isExpanded:true,
          items:[for(var i=0;i<groups.length;i++)DropdownMenuItem(value:i,child:Text('$i · '+groups[i].title,overflow:TextOverflow.ellipsis))],
          onChanged:(value){if(value!=null)setState((){_group=value;_index=0;});}),
        if(episodes.isNotEmpty)DropdownButton<int>(value:_index,isExpanded:true,
          items:[for(var i=0;i<episodes.length;i++)DropdownMenuItem(value:i,child:Text('$i · '+episodes[i].name,overflow:TextOverflow.ellipsis))],
          onChanged:(value){if(value!=null)setState(()=>_index=value);}),
        TextButton(onPressed:episodes.isEmpty?null:_template,child:Text(es?'Añadir plantilla del episodio elegido':'Add template for selected episode')),
        TextField(controller:_input,minLines:6,maxLines:16,decoration:InputDecoration(
          border:const OutlineInputBorder(),errorText:_error==null?null:(es?'JSON o intervalos inválidos.':'Invalid JSON or intervals.'))),
        Text(es?'edition: unknown, television, bluray, uncut, censored, extended. [] elimina los intervalos guardados.':
          'edition: unknown, television, bluray, uncut, censored, extended. [] removes saved intervals.'),
      ])),actions:[
        TextButton(onPressed:()=>Navigator.pop(context),child:Text('detail.close'.i18n)),
        FilledButton(onPressed:(){
          try{
            if(_input.text.length>512*1024)throw const FormatException();
            final raw=jsonDecode(_input.text);
            if(raw is! List<Object?>||raw.length>500)throw const FormatException();
            final rows=raw.map(EpisodeTimelineBinding.decode).whereType<EpisodeTimelineBinding>().toList();
            if(rows.length!=raw.length)throw const FormatException();
            Navigator.pop(context,rows);
          }catch(_){setState(()=>_error='invalid');}
        },child:Text(es?'Guardar':'Save')),
      ]);
  }
}
