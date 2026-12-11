import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:jiruhub/data/services/anime_scene_lookup.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/pages/search/search_page.dart';
import 'package:url_launcher/url_launcher.dart';

String sceneText(BuildContext context,String es,String en){
  var language=Localizations.localeOf(context).languageCode;
  try{
    final configured=JiruHubStorage.getSetting(SettingKey.language);
    if(configured is String)language=configured.split(RegExp(r'[-_]')).first;
  }catch(_){/* Use the framework locale before settings initialize. */}
  return language=='es'?es:en;
}

class IdentifyAnimePage extends StatefulWidget {
  const IdentifyAnimePage({super.key});
  @override
  State<IdentifyAnimePage> createState()=>_IdentifyAnimePageState();
}

class _IdentifyAnimePageState extends State<IdentifyAnimePage> {
  static const _clipboard=MethodChannel('sameeri/anime_scene_clipboard');
  final _lookup=AnimeSceneLookup();
  List<Uint8List> _frames=const [];
  SceneSearchResult? _result;
  CancelToken? _operation;
  String? _error;
  bool _searching=false;
  int _done=0,_total=0;

  bool get _busy=>_operation!=null;
  bool get _desktopClipboard=>Platform.isWindows||Platform.isLinux;
  String _t(String es,String en)=>sceneText(context,es,en);

  String _message(String code)=>switch(code){
    'imageSize'=>_t('Imagen demasiado grande o vacía. Máximo 24 MiB y 32 megapíxeles.',
      'Image too large or empty. Maximum 24 MiB and 32 megapixels.'),
    'invalidImage'=>_t('No se pudo leer la imagen. Prueba una captura JPG, PNG o WEBP.',
      'Could not read the image. Try a JPG, PNG or WEBP screenshot.'),
    'clipboardEmpty'=>_t('El portapapeles no contiene una imagen. Copia una captura primero.',
      'No image in the clipboard. Copy a screenshot first.'),
    'clipboardUnavailable'=>_t('No se pudo leer el portapapeles. Usa Seleccionar imagen.',
      'Could not read the clipboard. Use Select image.'),
    'clipSize'=>_t('Selecciona un archivo local de hasta 250 MiB.','Select a local file up to 250 MiB.'),
    'clipDuration'=>_t('El vídeo debe durar entre 0,1 segundos y 3 minutos.',
      'The clip must be between 0.1 seconds and 3 minutes long.'),
    'invalidClip'=>_t('No se pudieron extraer escenas de ese archivo.','Could not extract frames from that file.'),
    'clipTimeout'=>_t('Se agotó el tiempo al analizar el vídeo. Prueba un recorte más corto.',
      'Video processing timed out. Try a shorter clip.'),
    'clipUnsupported'=>_t('Importa una captura en este dispositivo.','Import a screenshot on this device.'),
    'ffmpegMissing'=>_t('Para importar vídeos, instala FFmpeg (ffmpeg y ffprobe en PATH). Puedes identificar capturas sin instalar nada.',
      'Video import requires FFmpeg (ffmpeg and ffprobe on PATH). Screenshots work without it.'),
    'quota'=>_t('trace.moe ha limitado las consultas. Inténtalo más tarde.',
      'trace.moe is rate limiting searches. Try again later.'),
    'timeout'=>_t('La búsqueda tardó demasiado. Inténtalo de nuevo.','Search timed out. Try again.'),
    'network'=>_t('No hay conexión con trace.moe. Comprueba internet.',
      'Could not reach trace.moe. Check your connection.'),
    'providerUnavailable'||'providerResponse'=>_t('El servicio de identificación no respondió correctamente. Inténtalo más tarde.',
      'The recognition service did not respond correctly. Try again later.'),
    'openLink'=>_t('No se pudo abrir AniList.','Could not open AniList.'),
    _=>_t('No se pudo completar la operación.','Could not complete the operation.'),
  };

  void _replaceFrames(List<Uint8List> frames){
    for(final old in _frames){unawaited(MemoryImage(old).evict());}
    _frames=frames;_result=null;
  }

  Future<void> _prepare(Future<List<Uint8List>> Function(CancelToken) load) async{
    if(_busy)return;
    final token=CancelToken();
    setState((){_operation=token;_searching=false;_error=null;});
    try{
      final frames=await load(token);
      checkSceneCancellation(token);
      if(!mounted||!identical(_operation,token)||frames.isEmpty)return;
      setState(()=>_replaceFrames(frames));
    } on SceneLookupFailure catch(e){
      if(mounted&&!token.isCancelled)setState(()=>_error=e.code);
    }catch(_){
      if(mounted&&!token.isCancelled)setState(()=>_error='invalidImage');
    }finally{
      if(mounted&&identical(_operation,token))setState(()=>_operation=null);
    }
  }

  Future<void> _pick({bool video=false})=>_prepare((token)async{
    final result=await FilePicker.platform.pickFiles(type:FileType.custom,
      allowedExtensions:video?AnimeSceneClip.extensions:['jpg','jpeg','png','webp','gif','bmp'],
      allowMultiple:false,withData:false);
    checkSceneCancellation(token);
    final path=result?.files.single.path;
    if(path==null)return const [];
    if(video)return AnimeSceneClip.frames(path,token);
    return [await readSceneImage(path)];
  });

  Future<void> _paste()=>_prepare((token)async{
    final Uint8List? bytes;
    try{
      bytes=await _clipboard.invokeMethod<Uint8List>('readImage').timeout(const Duration(seconds:8));
    }catch(_){throw const SceneLookupFailure('clipboardUnavailable');}
    checkSceneCancellation(token);
    if(bytes==null||bytes.isEmpty)throw const SceneLookupFailure('clipboardEmpty');
    return [await normalizeSceneImage(bytes)];
  });

  Future<void> _identify()async{
    if(_busy||_frames.isEmpty)return;
    final token=CancelToken();
    final frames=List<Uint8List>.of(_frames);
    setState((){_operation=token;_searching=true;_error=null;_result=null;_done=0;_total=frames.length;});
    try{
      final result=await _lookup.search(frames,token,onProgress:(done,total){
        if(mounted&&!token.isCancelled&&identical(_operation,token)){
          setState((){_done=done;_total=total;});
        }
      });
      if(mounted&&!token.isCancelled&&identical(_operation,token))setState(()=>_result=result);
    } on SceneLookupFailure catch(e){
      if(mounted&&!token.isCancelled)setState(()=>_error=e.code);
    }catch(_){
      if(mounted&&!token.isCancelled)setState(()=>_error='network');
    }finally{
      if(mounted&&identical(_operation,token))setState((){_operation=null;_searching=false;});
    }
  }

  Future<void> _search(SceneMatch match)async{
    if(Platform.isAndroid){
      await Get.to<void>(()=>SearchPage(initialQuery:match.searchTitle,initialType:ExtensionType.bangumi));
    }else{
      await router.push<void>(Uri(path:'/search',queryParameters:{
        'q':match.searchTitle,'type':'anime'}).toString());
    }
  }

  Future<void> _anilist(SceneMatch match)async{
    try{
      if(!await launchUrl(Uri.https('anilist.co','/anime/'+match.anilistId.toString()),
        mode:LaunchMode.externalApplication))throw StateError('openLink');
    }catch(_){if(mounted)setState(()=>_error='openLink');}
  }

  String _time(double value){
    final seconds=value.floor(),minutes=seconds~/60;
    return minutes.toString()+':'+(seconds%60).toString().padLeft(2,'0');
  }

  @override
  void dispose(){
    _operation?.cancel();
    _lookup.close();
    _replaceFrames(const []);
    super.dispose();
  }

  Widget _match(SceneMatch match,int index){
    final score=(match.similarity*100).toStringAsFixed(1)+'%';
    final strong=match.similarity>=.90;
    return Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(
      crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(index==0?_t('Mejor coincidencia','Best match'):_t('Otra coincidencia','Other match'),
          style:Theme.of(context).textTheme.labelMedium),
        const SizedBox(height:6),
        Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
          if(match.preview!=null)...[
            ClipRRect(borderRadius:BorderRadius.circular(8),
              child:Image.network(match.preview.toString(),width:118,height:80,
                fit:BoxFit.cover,cacheWidth:384,
                errorBuilder:(_,__,___)=>const SizedBox(width:118,height:80,
                  child:Center(child:Icon(Icons.image_not_supported_outlined))))),
            const SizedBox(width:12),
          ],
          Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text(match.title,style:Theme.of(context).textTheme.titleMedium),
            if(match.romaji.isNotEmpty&&match.romaji!=match.title)
              Text(match.romaji,style:Theme.of(context).textTheme.bodySmall),
            const SizedBox(height:6),
            Text(score+' '+_t('de similitud','similarity')+' · '+
              (strong?_t('Coincidencia probable','Likely match'):_t('Coincidencia incierta','Uncertain match'))),
            Text((match.episode==null?_t('Episodio no identificado','Episode unknown'):
              _t('Episodio ','Episode ')+match.episode!)+' · '+_time(match.from)),
            if((_result?.searchedFrames??0)>1&&match.agreement>0)
              Text(match.agreement.toString()+'/'+_result!.searchedFrames.toString()+
                ' '+_t('fotogramas coincidentes','matching frames')),
          ])),
        ]),
        const SizedBox(height:8),
        Wrap(spacing:8,runSpacing:6,children:[
          FilledButton.tonalIcon(onPressed:()=>_search(match),icon:const Icon(Icons.search),
            label:Text(_t('Buscar en ERI','Search in ERI'))),
          TextButton.icon(onPressed:()=>_anilist(match),icon:const Icon(Icons.open_in_new),
            label:const Text('AniList')),
        ]),
      ],
    )));
  }

  @override
  Widget build(BuildContext context){
    final result=_result;
    return Material(color:Colors.transparent,child:SafeArea(child:CallbackShortcuts(
      bindings:{if(_desktopClipboard)const SingleActivator(LogicalKeyboardKey.keyV,control:true):(){
        if(!_busy)unawaited(_paste());
      }},
      child:Focus(autofocus:true,child:ListView(padding:const EdgeInsets.all(20),children:[
        Text(_t('Identificar anime','Identify anime'),style:Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height:6),
        Text(_t('¿Viste una escena en un Reel o una imagen sin título? Importa una captura para buscar su origen.',
          'Saw an anime scene in a reel or an image without a title? Import a screenshot to find its source.')),
        const SizedBox(height:16),
        Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(
          crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            if(_frames.isEmpty)const Padding(padding:EdgeInsets.all(24),
              child:Icon(Icons.image_search_outlined,size:64))
            else Center(child:Wrap(alignment:WrapAlignment.center,spacing:10,runSpacing:10,children:[
              for(final bytes in _frames)ClipRRect(borderRadius:BorderRadius.circular(8),
                child:Image.memory(bytes,width:220,height:132,fit:BoxFit.contain,
                  errorBuilder:(_,__,___)=>const SizedBox(width:220,height:132,
                    child:Icon(Icons.broken_image_outlined)))),
            ])),
            const SizedBox(height:12),
            Wrap(alignment:WrapAlignment.center,spacing:8,runSpacing:8,children:[
              OutlinedButton.icon(key:const Key('scene-select-image'),onPressed:_busy?null:()=>_pick(),
                icon:const Icon(Icons.image_outlined),label:Text(_t('Seleccionar imagen','Select image'))),
              if(_desktopClipboard)OutlinedButton.icon(key:const Key('scene-paste-image'),onPressed:_busy?null:_paste,
                icon:const Icon(Icons.content_paste),label:Text(_t('Pegar imagen','Paste image'))),
              if(AnimeSceneClip.supported)OutlinedButton.icon(onPressed:_busy?null:()=>_pick(video:true),
                icon:const Icon(Icons.video_file_outlined),label:Text(_t('Importar vídeo corto','Import short video'))),
              if(_frames.isNotEmpty)TextButton(onPressed:_busy?null:()=>setState((){
                _replaceFrames(const []);_error=null;
              }),child:Text(_t('Quitar','Clear'))),
            ]),
            const SizedBox(height:12),
            Text(_t('Al pulsar Identificar se enviarán solo las capturas mostradas a trace.moe. '
              'ERI no guarda las imágenes ni sube el vídeo completo. Los resultados incluyen datos de AniList.',
              'Identify sends only the displayed frames to trace.moe. ERI does not save your images or upload the full video. Results include AniList data.'),
              textAlign:TextAlign.center,style:Theme.of(context).textTheme.bodySmall),
            const SizedBox(height:12),
            FilledButton.icon(key:const Key('scene-identify'),onPressed:_busy||_frames.isEmpty?null:_identify,
              icon:const Icon(Icons.search),label:Text(_t('Identificar anime','Identify anime'))),
            if(_busy)...[
              const SizedBox(height:10),
              LinearProgressIndicator(value:_searching&&_total>0?_done/_total:null),
              Text(_searching?_t('Buscando escena ','Searching frame ')+_done.toString()+'/'+_total.toString()
                :_t('Preparando archivo local…','Preparing local file…')),
              TextButton(onPressed:()=>_operation?.cancel(),child:Text(_t('Cancelar','Cancel'))),
            ],
          ],
        ))),
        if(_error!=null)Padding(padding:const EdgeInsets.symmetric(vertical:10),
          child:Text(_message(_error!),style:TextStyle(color:Theme.of(context).colorScheme.error))),
        if(result!=null)...[
          const SizedBox(height:18),
          Text(_t('Coincidencias','Matches'),style:Theme.of(context).textTheme.titleLarge),
          if(result.warning!=null)Text(_t('Búsqueda parcial. ','Partial search. ')+_message(result.warning!)),
          if(result.matches.isEmpty)Text(_t('No se encontraron coincidencias. Prueba una escena más nítida o un fotograma sin texto.',
            'No matches found. Try a clearer scene or a frame without overlaid text.')),
          for(var i=0;i<result.matches.length;i++)_match(result.matches[i],i),
          const SizedBox(height:8),
          Text(_t('La similitud no garantiza la identidad. Las escenas editadas, fan art o animes sin indexar pueden no coincidir. '
            'El minuto corresponde a la edición indexada; no se elige un episodio de otra fuente automáticamente.',
            'Similarity is not certainty. Edited scenes, fan art and unindexed anime may not match. '
            'The timestamp refers to the indexed edition; ERI does not automatically choose an episode from another source.'),
            style:Theme.of(context).textTheme.bodySmall),
        ],
      ])),
    )));
  }
}
