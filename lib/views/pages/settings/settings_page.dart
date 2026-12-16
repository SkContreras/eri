import 'package:jiruhub/controllers/tracking_page_controller.dart';
import 'package:jiruhub/data/providers/tmdb_credential.dart';
import 'package:jiruhub/views/dialogs/anilist_login_dialog.dart';
import 'package:jiruhub/data/services/detail_crosswalk.dart';
import 'package:jiruhub/services/discord/discord_episode.dart';
import 'package:jiruhub/services/discord/discord_playback.dart';
import 'package:jiruhub/views/widgets/settings/discord_settings.dart';
import 'dart:async';
import 'package:jiruhub/views/pages/settings/community_settings.dart';
import 'package:jiruhub/views/pages/settings/profile_settings.dart';
import 'dart:io';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:jiruhub/models/home_media_preferences.dart';
import 'package:jiruhub/models/home_trailer_audio.dart';
import 'package:jiruhub/services/media/preview_session.dart';
import 'package:jiruhub/services/media/episode_render_mode.dart';
import 'package:jiruhub/data/providers/hero_tmdb_artwork.dart';
import 'package:jiruhub/data/providers/imdb_rating_provider.dart';
import 'package:jiruhub/models/home_performance_profile.dart';

import 'package:file_picker/file_picker.dart';
import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:flutter_i18n/flutter_i18n.dart';
import 'package:get/get.dart';
import 'package:jiruhub/data/providers/tmdb_provider.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/providers/anime_themes_provider.dart';
import 'package:jiruhub/data/services/offline_anime_database.dart';
import 'package:jiruhub/data/providers/aniskip_provider.dart';
import 'package:jiruhub/data/services/unified_catalog_store.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/data/services/anime_lists_store.dart';
import 'package:jiruhub/data/services/anime_lists_mapping.dart';
import 'package:jiruhub/data/services/offline_anime_index.dart';
import 'package:jiruhub/controllers/application_controller.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/utils/log.dart';
import 'package:jiruhub/utils/request.dart';
import 'package:jiruhub/views/dialogs/bt_dialog.dart';
import 'package:jiruhub/controllers/extension/extension_repo_controller.dart';
import 'package:jiruhub/controllers/settings_controller.dart';
import 'package:jiruhub/views/pages/tracking/anilist_tracking_page.dart';
import 'package:jiruhub/views/widgets/settings/settings_category_layout.dart';
import 'package:jiruhub/views/widgets/button.dart';
import 'package:jiruhub/views/widgets/messenger.dart';
import 'package:jiruhub/utils/settings_validation.dart';
import 'package:jiruhub/controllers/main_controller.dart';
import 'package:jiruhub/data/services/episode_download_resolver.dart';
import 'package:jiruhub/views/pages/downloads_page.dart' show downloadSize;
import 'package:jiruhub/views/widgets/settings/settings_input_tile.dart';
import 'package:jiruhub/views/widgets/settings/settings_radios_tile.dart';
import 'package:jiruhub/views/widgets/settings/settings_switch_tile.dart';
import 'package:jiruhub/views/widgets/settings/settings_tile.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/data/services/home_activity_store.dart';
import 'package:jiruhub/data/services/recommendation_diagnostics.dart';
import 'package:jiruhub/data/services/recommendation_interaction_store.dart';
import 'package:jiruhub/data/services/recommendation_presentation_cache.dart';
import 'package:jiruhub/data/services/progress_snapshot.dart';
import 'package:jiruhub/views/widgets/settings/recommendation_evaluation_view.dart';
import 'package:jiruhub/data/services/playback_taste_store.dart';
import 'package:jiruhub/utils/application.dart';
import 'package:jiruhub/views/widgets/platform_widget.dart';
import 'package:share_plus/share_plus.dart';
import 'package:jiruhub/services/external_browser_service.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late SettingsController c;
  late final _changes = JiruHubStorage.settings.watch().where((event) =>
      event.key != SettingKey.windowSize &&
      event.key != SettingKey.windowPosition &&
      event.key != SettingKey.episodeProgress &&
      !event.key.toString().startsWith(ProgressSnapshot.prefix));
  bool _checkingTmdb = false;
  String? _tmdbStatus;

  @override
  void initState() {
    super.initState();
    c=Get.isRegistered<SettingsController>()?Get.find<SettingsController>():Get.put(SettingsController(),permanent:true);
  }

  Future<void> _saveTmdbCredential(String input) async {
    final value = input.trim();
    if (value == JiruHubStorage.getSetting(SettingKey.tmdbKey)) return;
    setState(() => _tmdbStatus = null);
    HeroTmdbArtwork.clear();
    try {
      await JiruHubStorage.setSetting(SettingKey.tmdbKey, value);
    } catch (_) {
      if(mounted)setState(()=>_tmdbStatus='settings.save-failed'.i18n);
      rethrow;
    }
  }

  Future<void> _checkTmdbCredential() async {
    if (_checkingTmdb) return;
    final value = JiruHubStorage.getSetting(SettingKey.tmdbKey);
    setState(() {
      _checkingTmdb = true;
      _tmdbStatus = null;
    });
    TmdbCredentialCheck result;
    try{result=await TmdbApi.checkCredential(value);}catch(_){result=TmdbCredentialCheck.unavailable;}
    if (!mounted) return;

    setState(() {
      _checkingTmdb = false;
      if (value != JiruHubStorage.getSetting(SettingKey.tmdbKey)) return;
      _tmdbStatus = switch (result) {
        TmdbCredentialCheck.missing => 'Introduce una clave API o un token de lectura.',
        TmdbCredentialCheck.invalidFormat => 'El formato de la credencial no es válido.',
        TmdbCredentialCheck.accepted => 'TMDB aceptó la credencial.',
        TmdbCredentialCheck.rejected => 'TMDB rechazó la credencial.',
        TmdbCredentialCheck.rateLimited => 'TMDB limitó las solicitudes. Inténtalo más tarde.',
        TmdbCredentialCheck.unavailable => 'No se pudo comprobar la credencial con TMDB.',
      };
    });
  }

  Widget _sourceQualitySettings(){
    final es=_spanish;
    final pref=UnifiedCatalogStore.preference(null);
    final sources=<String,String>{
      for(final e in ExtensionUtils.runtimes.entries)
        if(e.value.isAvailable&&e.value.extension.type==ExtensionType.bangumi&&!e.value.extension.nsfw&&SearchSourceAccess.canOpen(e.key))
          e.key:e.value.extension.name,
    };
    final chosen=pref.package!=null&&sources.containsKey(pref.package)?pref.package:null;
    final sourceChoices=<String,String>{es?'Sin fuente preferida':'No preferred source':'',for(final e in sources.entries)'${e.value} (${e.key})':e.key};
    Future<void> save(SourcePreference value)async{
      await UnifiedCatalogStore.savePreference(null,value);
      final saved=UnifiedCatalogStore.preference(null);
      if(saved.mode!=value.mode||saved.package!=value.package||saved.audio!=value.audio||saved.edition!=value.edition||saved.recover!=value.recover)throw StateError('Preference not saved');
      if(mounted)setState((){});
    }
    return SettingsSection(icon:Icons.high_quality_outlined,
      title:es?'Evaluación y selección de fuentes':'Source evaluation and selection',
      subTitle:es?'Calidad, estabilidad, consumo y preferencias globales':'Quality, stability, data and global preferences',
      content:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        SettingsRadiosTile<SourceMode>(title:es?'Modo predeterminado':'Default mode',
          itemNameValue:{for(final m in SourceMode.values)
            if(chosen!=null||m!=SourceMode.manual&&m!=SourceMode.favorite)'detail.catalog-mode-${m.name}'.i18n:m},
          buildSubtitle:()=>chosen==null?_t('Selecciona una fuente preferida antes del modo manual o favorito.','Select a preferred source before manual or favorite mode.'):'',
          buildGroupValue:()=>UnifiedCatalogStore.preference(null).mode,applyValue:(mode)async{
            final now=UnifiedCatalogStore.preference(null);
            await save(SourcePreference(mode:mode,package:chosen,audio:now.audio,edition:now.edition,recover:now.recover));
          }),
        SettingsRadiosTile<String>(title:es?'Fuente favorita':'Preferred source',itemNameValue:sourceChoices,
          buildGroupValue:()=>chosen??'',applyValue:(value)async{
            final now=UnifiedCatalogStore.preference(null);
            await save(SourcePreference(mode:value.isEmpty&&(now.mode==SourceMode.manual||now.mode==SourceMode.favorite)?SourceMode.auto:now.mode,
              package:value.isEmpty?null:value,audio:now.audio,edition:now.edition,recover:now.recover));
          }),
        SettingsSwitchTile(title:es?'Probar otras extensiones automáticamente':'Try other extensions automatically',
          buildSubtitle:()=>es?'Si falla la reproducción, busca el mismo episodio en las extensiones activas antes de usar la web. El modo manual conserva la fuente elegida.':
            'If playback fails, try the same episode on enabled extensions before using the web. Manual mode keeps the selected source.',
          buildValue:()=>UnifiedCatalogStore.preference(null).recover,onChanged:(value)async{
            final now=UnifiedCatalogStore.preference(null);
            await save(SourcePreference(mode:now.mode,package:now.package,audio:now.audio,edition:now.edition,recover:value));
          }),
        SettingsSwitchTile(title:es?'Comparar manifiestos antes de reproducir':'Compare manifests before playback',
          buildSubtitle:()=>es?'Hasta tres extensiones compatibles y un presupuesto de nueve segundos. No descarga segmentos de video. Al desactivar se utiliza el historial y solo se resuelve la primera fuente.':
            'Up to three compatible extensions within nine seconds. No video segments downloaded. Off uses history and resolves only the first source.',
          buildValue:()=>UnifiedCatalogStore.qualityProbeEnabled,onChanged:(value)async{
            await JiruHubStorage.settings.put(UnifiedCatalogStore.qualityProbeKey,value);
            if(mounted)setState((){});
          }),
        SettingsSwitchTile(title:es?'Aprender de la reproducción local':'Learn from local playback',
          buildSubtitle:()=>es?'Registra resolución, tiempo de inicio, interrupciones y errores por versión y servidor. No envía datos a terceros. Las mediciones caducan a los 30 días.':
            'Records resolution, startup time, stalls and errors by version and server. No third-party telemetry. Measurements expire after 30 days.',
          buildValue:()=>UnifiedCatalogStore.qualityLearningEnabled,onChanged:(value)async{
            await UnifiedCatalogStore.setQualityLearning(value);
            if(UnifiedCatalogStore.qualityLearningEnabled!=value)throw StateError('Preference not saved');
            if(mounted)setState((){});
          }),
        SettingsTile(title:es?'Restablecer mediciones de calidad':'Reset quality measurements',
          buildSubtitle:()=>es?'Solo elimina estadísticas de fuentes; conserva biblioteca, preferencias e historial de episodios.':
            'Removes source statistics only; keeps library, preferences and episode history.',
          onTap:()async{
            if(!await _confirm(_t('Restablecer mediciones','Reset measurements'),_t('Solo se eliminan estadísticas de fuentes.','Only source statistics will be removed.')))return;
            await UnifiedCatalogStore.clearQuality();
            if(JiruHubStorage.settings.containsKey(UnifiedCatalogStore.qualityKey)||JiruHubStorage.settings.containsKey(UnifiedCatalogStore.legacyQualityKey))throw StateError('Reset failed');
            _notice('common.save-success'.i18n);
          }),
      ]),
    );
  }

  Widget _episodeCrosswalkSettings(){
    final es=_spanish;
    return SettingsSection(icon:Icons.compare_arrows,
      title:es?'Equivalencias de episodios':'Episode crosswalks',
      subTitle:'Anime-Lists · AniDB / TMDB',
      content:FutureBuilder<void>(future:_crosswalkInit??=AnimeListsStore.initialize(),builder:(context,_)=>
        ValueListenableBuilder<AnimeListsStatus>(valueListenable:AnimeListsStore.status,builder:(context,state,_){
          return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            Text(state.digest==null?(es?'Sin índice importado.':'No imported index.'):
              '${state.count} ${es?"equivalencias":"mappings"} · SHA-256 ${state.digest!.substring(0,12)}'),
            if(state.busy)const LinearProgressIndicator(),
            if(state.error!=null)Text(es?'Importación rechazada; se conserva el índice anterior.':'Import rejected; previous index retained.'),
            SettingsTile(title:es?'Importar o actualizar XML':'Import or update XML',
              buildSubtitle:()=>es?'Selecciona una copia autorizada de anime-list.xml o anime-list-master.xml. Solo se usan los campos TMDB explícitos.':
                'Select an authorized copy of anime-list.xml or anime-list-master.xml. Only explicit TMDB fields are used.',
              onTap:state.busy?null:()async{
                final picked=await FilePicker.platform.pickFiles(type:FileType.custom,allowedExtensions:['xml']);
                final path=picked?.files.single.path;
                if(path!=null)await AnimeListsStore.importFile(path);
              }),
            SettingsTile(title:_t('Importar identificadores de Fribb','Import Fribb IDs'),
              buildSubtitle:()=>_t('Amplía el índice incluido con anime-list-full.json. Solo se guardan identificadores.',
                'Extend the built-in index with anime-list-full.json. Only IDs are stored.'),
              onTap:()async{
                try{
                  final file=await FilePicker.platform.pickFiles(type:FileType.custom,allowedExtensions:['json']);
                  final path=file?.files.single.path;
                  if(path==null||!mounted)return;
                  final count=await DetailCrosswalk.importFile(path);
                  if(mounted)_notice(_t('$count equivalencias importadas.','$count mappings imported.'));
                }catch(_){if(mounted)_notice(_t('Archivo de equivalencias inválido.','Invalid mapping file.'));}
              }),
            SettingsTile(title:'Fribb / anime-lists',onTap:()=>_openLink(Uri.parse(DetailCrosswalk.source))),
            SettingsTile(title:_t('Restablecer identificadores incluidos','Restore built-in IDs'),onTap:()async{
              if(await _confirm(_t('Restablecer índice','Reset index'),_t('Se eliminarán solo los identificadores importados de Fribb.','Remove only imported Fribb IDs.'))){
                try{await DetailCrosswalk.remove();if(mounted)_notice(_t('Índice restablecido.','Index reset.'));}
                catch(_){if(mounted)_notice(_t('No se pudo restablecer el índice.','Could not reset index.'));}
              }
            }),
            SettingsTile(title:'Anime-Lists',buildSubtitle:()=>es?'Fuente original; verifica los derechos de uso.':'Original source; verify your usage rights.',
              onTap:()=>_openLink(Uri.parse(AnimeListsMapping.repository))),
            if(state.digest!=null)SettingsTile(title:es?'Eliminar equivalencias importadas':'Remove imported mappings',
              onTap:state.busy?null:()async{
                if(await _confirm(_t('Eliminar equivalencias importadas','Remove imported mappings'),_t('Se eliminará el índice local de equivalencias.','The local mapping index will be removed.')))await AnimeListsStore.remove();
              }),
          ]);
        })),
    );
  }

  Widget _offlineIdentitySettings(){
    final es=_spanish;
    return SettingsSection(icon:Icons.storage_outlined,
      title:es?'Identidad de anime sin conexión':'Offline anime identity',
      subTitle:es?'Manami · Anime Offline Database':'Manami · Anime Offline Database',
      content:ValueListenableBuilder<OfflineIndexStatus>(
        valueListenable:OfflineAnimeDatabase.status,builder:(context,state,_){
          final ready=state.version!=null;
          final size=(state.bytes/1024/1024).toStringAsFixed(1);
          return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            Text(ready?'Manami ${state.version} · ${state.count} ${es?"registros":"records"} · ${size} MiB (JSONL)':
              (es?'No instalada. Descarga el catálogo público para reconocer alias e IDs sin Internet.':'Not installed. Download the public catalog to resolve aliases and IDs offline.')),
            if(state.updating)const Padding(padding:EdgeInsets.symmetric(vertical:10),child:LinearProgressIndicator()),
            if(state.error!=null)Text(es?'No se pudo completar la operación. Se conserva el índice anterior si existe.':'Operation failed. The previous index is retained if present.'),
            SettingsTile(title:ready?(es?'Buscar actualización':'Check for update'):(es?'Descargar e indexar':'Download and index'),
              buildSubtitle:()=>es?'Descarga JSONL oficial (aprox. 60 MiB en la versión consultada), verifica SHA-256 y crea un índice local.':'Download the official JSONL (about 60 MiB in the reviewed release), verify SHA-256 and build a local index.',
              onTap:state.updating?null:()async{await OfflineAnimeDatabase.update();}),
            SettingsSwitchTile(title:es?'Actualización automática semanal':'Weekly automatic update',
              buildSubtitle:()=>es?'Consulta GitHub mientras la aplicación está abierta. No envía tus búsquedas, biblioteca ni historial.':'Checks GitHub while the app is open. Does not send searches, library or history.',
              buildValue:()=>OfflineAnimeDatabase.auto,onChanged:(value)async{
                await OfflineAnimeDatabase.setAuto(value);
                if(mounted)setState((){});
              }),
            SettingsTile(title:'Manami — Anime Offline Database',buildSubtitle:()=>OfflineAnimeIndex.license,
              onTap:()=>_openLink(Uri.parse(OfflineAnimeIndex.repository))),
            if(ready)SettingsTile(title:es?'Eliminar índice local':'Remove local index',
              buildSubtitle:()=>es?'No elimina favoritos ni historial.':'Does not remove favorites or history.',
              onTap:state.updating?null:()async{
                if(await _confirm(_t('Eliminar índice local','Remove local index'),_t('No elimina favoritos ni historial.','Does not remove favorites or history.')))await OfflineAnimeDatabase.remove();
              }),
          ]);
        }),
    );
  }

  // Hive stores legacy dynamic values. Validate them at the UI boundary.
  T _setting<T>(String key,T fallback) {
    final Object? value=JiruHubStorage.getSetting(key);
    return value is T?value:fallback;
  }

  double _numberSetting(String key,double fallback) {
    final Object? value=JiruHubStorage.getSetting(key);
    return value is num&&value.isFinite?value.toDouble():fallback;
  }

  String _userAgent() {
    final Object? value=JiruHubStorage.getUASetting();
    return value is String?value:'';
  }


  bool get _spanish=>_setting(SettingKey.language,'en')=='es';
  String _t(String es,String en)=>_spanish?es:en;
  bool _exportingLogs=false,_checkingUpdate=false;
  Future<void>? _crosswalkInit;
  Future<bool> _confirm(String title,String description)async{
    if(!mounted)return false;
    if(Platform.isAndroid){
      return await showDialog<bool>(context:context,builder:(c)=>AlertDialog(
        title:Text(title),content:Text(description),actions:[
          TextButton(onPressed:()=>Navigator.of(c).pop(false),child:Text('common.cancel'.i18n)),
          FilledButton(onPressed:()=>Navigator.of(c).pop(true),child:Text('common.confirm'.i18n)),
        ]))??false;
    }
    return await fluent.showDialog<bool>(context:context,builder:(c)=>fluent.ContentDialog(
      title:Text(title),content:Text(description),actions:[
        fluent.Button(onPressed:()=>Navigator.of(c).pop(false),child:Text('common.cancel'.i18n)),
        fluent.FilledButton(onPressed:()=>Navigator.of(c).pop(true),child:Text('common.confirm'.i18n)),
      ]))??false;
  }
  void _notice(String content,{bool error=false}){
    if(mounted)showPlatformSnackbar(context:context,content:content,title:error?'common.error'.i18n:'',
      severity:error?fluent.InfoBarSeverity.error:fluent.InfoBarSeverity.success);
  }
  Future<void> _openLink(Uri uri)async{
    if(!await ExternalBrowserService.open(uri))_notice('settings.action-failed'.i18n,error:true);
  }
  Future<void> _exportLogs()async{
    if(_exportingLogs)return;
    setState(()=>_exportingLogs=true);
    try{
      await MiruLog.flush();
      final file=File(MiruLog.logFilePath);
      if(!await file.exists()){_notice('settings.no-log-file'.i18n,error:true);return;}
      if(Platform.isAndroid){await Share.shareXFiles([XFile(file.path)]);}
      else{
        final destination=await FilePicker.platform.saveFile(type:FileType.custom,
          allowedExtensions:['log'],fileName:'sameeri.log');
        if(destination==null)return;
        if(File(destination).absolute.path!=file.absolute.path)await file.copy(destination);
        _notice('settings.log-exported'.i18n);
      }
    }catch(_){_notice('settings.action-failed'.i18n,error:true);}
    finally{if(mounted)setState(()=>_exportingLogs=false);}
  }
  Future<void> _checkUpdate()async{
    if(_checkingUpdate)return;
    setState(()=>_checkingUpdate=true);
    try{await ApplicationUtils.checkUpdate(context,showSnackbar:true);}
    finally{if(mounted)setState(()=>_checkingUpdate=false);}
  }
  Future<void> _importRatings()async{
    try{
      final selected=await FilePicker.platform.pickFiles(type:FileType.custom,allowedExtensions:['json']);
      final path=selected?.files.single.path;
      if(path==null)return;
      final file=File(path);
      if(await file.length()>2*1024*1024)throw const FormatException('File too large');
      final ratings=ImdbRatingProvider.parse(await file.readAsString());
      await JiruHubStorage.setSetting(SettingKey.homeImdbRatings,ratings);
      _notice('${ratings.length} ${_t("valoraciones importadas.","ratings imported.")}');
    }catch(_){_notice(_t('No se pudo importar el archivo. Revisa el formato y las correspondencias.',
      'Could not import the file. Check its format and mappings.'),error:true);}
  }
  Widget _skipControl(String label,String key,double fallback)=>SettingsIntpuTile(
    title:label,buildText:()=>_numberSetting(key,fallback).toString(),
    buildSubtitle:()=>_t('${_numberSetting(key,fallback)} segundos','${_numberSetting(key,fallback)} seconds'),
    validator:(raw){
      final value=double.tryParse(raw.trim().replaceAll(',','.'));
      return value==null||!value.isFinite||value.abs()>3600?'settings.invalid-skip'.i18n:null;
    },onChanged:(raw)=>JiruHubStorage.setSetting(key,double.parse(raw.trim().replaceAll(',','.'))));

  Widget _generalSection()=>SettingsSection(
        icon: fluent.FluentIcons.developer_tools,
        androidIcon: Icons.construction,
        title: 'settings.general'.i18n,
        subTitle: 'settings.general-subtitle'.i18n,
        content: Column(
          children: [
            // 语言设置
            SettingsRadiosTile<String>(
              title: 'settings.language'.i18n,
              itemNameValue: {
                'languages.be'.i18n: 'be',
                'languages.en'.i18n: 'en',
                'languages.es'.i18n: 'es',
                'languages.fr'.i18n: 'fr',
                'languages.hu'.i18n: 'hu',
                'languages.hi'.i18n: 'hi',
                'languages.id'.i18n: 'id',
                'languages.ja'.i18n: 'ja',
                'languages.pl'.i18n: 'pl',
                'languages.ru'.i18n: 'ru',
                'languages.ryu'.i18n: 'ryu',
                'languages.uk'.i18n: 'uk',
                'languages.zh'.i18n: 'zh',
                'languages.zhHant'.i18n: 'zhHant',
              },
              buildSubtitle: () => 'settings.language-subtitle'.i18n,
              applyValue: (value) async {
                await JiruHubStorage.setSetting(SettingKey.language, value);
                await I18nUtils.changeLanguage(value);
                if(mounted)setState((){});
              },
              buildGroupValue: () {
                return _setting(SettingKey.language,'en');
              },
            ),
            if (!Platform.isAndroid) SettingsTile(title:'settings.theme'.i18n,
              buildSubtitle:()=> 'settings.desktop-theme-fixed'.i18n),
            if (Platform.isAndroid) SettingsRadiosTile<String>(
              title: 'settings.theme'.i18n,
              itemNameValue: () {
                final map = {
                  'settings.theme-system'.i18n: 'system',
                  'settings.theme-light'.i18n: 'light',
                  'settings.theme-dark'.i18n: 'dark',
                };
                if (Platform.isAndroid) {
                  map['settings.theme-black'.i18n] = 'black';
                }
                return map;
              }(),
              buildSubtitle: () => 'settings.theme-subtitle'.i18n,
              applyValue: (value) => Get.find<ApplicationController>().changeTheme(value),
              buildGroupValue: () {
                return Get.find<ApplicationController>().themeText.value;
              },
            ),
            // 启动检查更新
            SettingsSwitchTile(
              title: 'settings.auto-check-update'.i18n,
              buildSubtitle: () => 'settings.auto-check-update-subtitle'.i18n,
              buildValue: () =>
                  _setting(SettingKey.autoCheckUpdate,true),
              onChanged: (value) => JiruHubStorage.setSetting(SettingKey.autoCheckUpdate,value),
            ),
            // NSFW
            SettingsSwitchTile(
              title: 'settings.nsfw'.i18n,
              buildSubtitle: () => "settings.nsfw-subtitle".i18n,
              buildValue: () {
                return _setting(SettingKey.enableNSFW,false);
              },
              onChanged: (value) async {
                await JiruHubStorage.setSetting(SettingKey.enableNSFW,value);
                if(Get.isRegistered<ExtensionRepoPageController>())unawaited(Get.find<ExtensionRepoPageController>().onRefresh());
              },
            ),
          ],
        ),
      );
  Widget _extensionsSection()=>SettingsSection(
        icon: fluent.FluentIcons.repo,
        androidIcon: Icons.extension,
        title: 'settings.extension'.i18n,
        subTitle: 'settings.extension-subtitle'.i18n,
        content: Column(
          children: [
            SettingsIntpuTile(
              title: 'settings.repo-url'.i18n,
              buildSubtitle: () {
                if (!Platform.isAndroid) {
                  return 'settings.repo-url-subtitle'.i18n;
                }
                return _setting(SettingKey.jiruhubRepoUrl,JiruHubStorage.extensionRepository);
              },
              validator:(value)=>SettingsValidation.repository(value)==null?'settings.invalid-repository'.i18n:null,
              onChanged: (value) async {
                final url=SettingsValidation.repository(value);
                if(url==null)throw const FormatException('Invalid repository');
                await JiruHubStorage.setSetting(SettingKey.jiruhubRepoUrl,url);
                if(Get.isRegistered<ExtensionRepoPageController>()) {
                  unawaited(Get.find<ExtensionRepoPageController>().onRefresh());
                }
              },
              buildText: () {
                return _setting(SettingKey.jiruhubRepoUrl,JiruHubStorage.extensionRepository);
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      );
  Widget _videoSection()=>SettingsSection(
        icon: fluent.FluentIcons.play,
        androidIcon: Icons.play_arrow,
        title: 'settings.video-player'.i18n,
        subTitle: 'settings.video-player-subtitle'.i18n,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SettingsTile(
              title: 'settings.bt-server'.i18n,
              buildSubtitle: () => "settings.bt-server-subtitle".i18n,
              trailing: PlatformWidget(
                androidWidget: TextButton(
                  onPressed: () {
                    showDialog<void>(
                      context: context,barrierDismissible:false,
                      builder: (context) => const BTDialog(),
                    );
                  },
                  child: Text('settings.bt-server-manager'.i18n),
                ),
                desktopWidget: fluent.FilledButton(
                  onPressed: () {
                    fluent.showDialog(
                      context: context,barrierDismissible:false,
                      builder: (context) => const BTDialog(),
                    );
                  },
                  child: Text('settings.bt-server-manager'.i18n),
                ),
              ),
            ),
            SettingsRadiosTile<String>(
              title: 'settings.external-player'.i18n,
              itemNameValue: () {
                if (Platform.isAndroid) {
                  return {
                    "settings.external-player-builtin".i18n: "built-in",
                    "VLC": "vlc",
                    "Other": "other",
                  };
                }
                if (Platform.isLinux) {
                  return {
                    "settings.external-player-builtin".i18n: "built-in",
                    "VLC": "vlc",
                    "mpv": "mpv",
                  };
                }
                return {
                  "settings.external-player-builtin".i18n: "built-in",
                  "VLC": "vlc",
                  if (Platform.isWindows) "mpv": "mpv",
                  "PotPlayer": "potplayer",
                };
              }(),
              buildSubtitle: () => FlutterI18n.translate(
                context,
                'settings.external-player-subtitle',
                translationParams: {
                  'player': _setting(SettingKey.videoPlayer,'built-in'),
                },
              ),
              applyValue: (value) => JiruHubStorage.setSetting(SettingKey.videoPlayer,value),
              buildGroupValue: () {
                return _setting(SettingKey.videoPlayer,'built-in');
              },
            ),
            if (Platform.isLinux || Platform.isWindows)
              SettingsRadiosTile<String>(
                title: (Platform.isLinux
                    ? 'settings.episode-acceleration-mode'
                    : 'settings.episode-render-mode').i18n,
                buildSubtitle: () => (Platform.isLinux
                    ? 'settings.episode-acceleration-mode-subtitle'
                    : 'settings.episode-render-mode-subtitle').i18n,
                itemNameValue: {
                  (Platform.isLinux
                      ? 'settings.episode-acceleration-auto'
                      : 'settings.episode-render-auto').i18n: EpisodeRenderMode.auto.name,
                  'settings.episode-render-hardware'.i18n: EpisodeRenderMode.hardware.name,
                  'settings.episode-render-software'.i18n: EpisodeRenderMode.software.name,
                },
                buildGroupValue: () => EpisodeRenderMode.fromSetting(
                  JiruHubStorage.getSetting(SettingKey.episodeRenderMode),
                ).name,
                applyValue: (value) => JiruHubStorage.setSetting(
                  SettingKey.episodeRenderMode, value,
                ),
              ),
            const SizedBox(height: 10),
            if (!Platform.isAndroid && !Platform.isIOS)
              SettingsRadiosTile<String>(
                key: const ValueKey('settings-floating-music'),
                title: _t('Música al cambiar de pestaña', 'Music when switching tabs'),
                buildSubtitle: () => _t(
                  'El minirreproductor mantiene la canción y la cola. Solo audio desactiva el vídeo para ahorrar recursos.',
                  'The mini player keeps your song and queue. Audio only disables video to save resources.',
                ),
                itemNameValue: {
                  _t('Vídeo flotante', 'Floating video'): 'video',
                  _t('Solo audio', 'Audio only'): 'audio',
                  _t('Pausar al salir', 'Pause when leaving'): 'pause',
                },
                buildGroupValue: () => _setting(SettingKey.musicFloating, 'video'),
                applyValue: (value) => JiruHubStorage.setSetting(SettingKey.musicFloating, value),
              ),
            SettingsSwitchTile(
              key: const ValueKey('settings-aniskip'),
              title: 'AniSkip',
              buildSubtitle: () => _t(
                'Detecta la introducción y los créditos. AniSkip recibe el ID de MyAnimeList, el número del episodio y su duración.',
                'Detect intros and credits. AniSkip receives the MyAnimeList ID, episode number and runtime.',
              ),
              buildValue: () => JiruHubStorage.getSetting(SettingKey.aniSkip) != false,
              onChanged: (value) async {
                await JiruHubStorage.setSetting(SettingKey.aniSkip, value);
                if (!value) AniSkipProvider.shared.clear();
                if (mounted) setState(() {});
              },
            ),
            SettingsSwitchTile(
              key: const ValueKey('settings-automatic-intro'),
              title: _t('Saltar introducciones automáticamente', 'Automatically skip intros'),
              enabled: JiruHubStorage.getSetting(SettingKey.aniSkip) != false,
              buildSubtitle: () => _t(
                'Tienes cinco segundos para cancelar el salto. Si desactivas esta opción, podrás saltar la introducción con un botón.',
                'You have five seconds to cancel the skip. When off, use the button to skip the intro manually.',
              ),
              buildValue: () => JiruHubStorage.getSetting(SettingKey.introAutoSkip) != false,
              onChanged: (value) => JiruHubStorage.setSetting(SettingKey.introAutoSkip, value),
            ),
            SettingsSwitchTile(
              key: const ValueKey('settings-automatic-next'),
              title: _t('Pasar al capítulo siguiente en los créditos', 'Play the next episode at the credits'),
              enabled: JiruHubStorage.getSetting(SettingKey.aniSkip) != false,
              buildSubtitle: () => _t(
                'Al comenzar los créditos se inicia una cuenta atrás de cinco segundos. Puedes cancelarla para seguir viendo.',
                'A five-second countdown starts at the credits. Cancel it to keep watching.',
              ),
              buildValue: () => JiruHubStorage.getSetting(SettingKey.creditsAutoNext) != false,
              onChanged: (value) => JiruHubStorage.setSetting(SettingKey.creditsAutoNext, value),
            ),
            if (!Platform.isAndroid) ...[
              Text("settings.skip-interval".i18n),
              const SizedBox(height: 2),
              Text(
                "settings.skip-interval-subtitle".i18n,
                style: const TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 15),
              _skipControl('I',SettingKey.keyI,10),
              _skipControl('J',SettingKey.keyJ,-10),
              _skipControl('←',SettingKey.arrowLeft,-2),
              _skipControl('→',SettingKey.arrowRight,2),
            ]
          ],
        ),
      );
  Widget _readerSection()=>SettingsSection(
        icon: fluent.FluentIcons.reading_mode,
        androidIcon: Icons.image,
        title: 'settings.comic-reader'.i18n,
        subTitle: 'settings.comic-reader-subtitle'.i18n,
        content: Column(
          children: [
            SettingsRadiosTile<String>(
              title: 'settings.default-reader-mode'.i18n,
              itemNameValue: () {
                final map = {
                  'comic-settings.standard'.i18n: 'standard',
                  'comic-settings.right-to-left'.i18n: 'rightToLeft',
                  'comic-settings.web-tonn'.i18n: 'webTonn',
                };
                return map;
              }(),
              buildSubtitle: () => 'settings.comic-reader-subtitle'.i18n,
              applyValue: (value) => JiruHubStorage.setSetting(SettingKey.readingMode,value),
              buildGroupValue: () {
                return _setting(SettingKey.readingMode,'standard');
              },
            ),
          ],
        ),
      );
  Widget _discordSection() => SettingsSection(
    icon: Icons.sports_esports_outlined,
    title: 'Discord Rich Presence',
    subTitle: _t('Actividad del reproductor integrado', 'Built-in player activity'),
    content: DiscordSettings(
      es: _spanish,
      options: DiscordOptions.read(JiruHubStorage.getSetting(SettingKey.discordPresence)),
      save: (next) => JiruHubStorage.setSetting(SettingKey.discordPresence, next.toMap()),
      openPortal: () => _openLink(Uri.parse('https://discord.com/developers/applications')),
    ),
  );

  Future<void> _toggleAniList() async {
    final tracking = Get.isRegistered<TrackingPageController>()
        ? Get.find<TrackingPageController>() : Get.put(TrackingPageController());
    if (_setting(SettingKey.aniListToken,'').isEmpty) {
      await linkAniList(context,tracking);
    } else {
      await tracking.logoutAniList();
    }
    if (mounted) setState(() {});
  }

  Widget _trackingSection() {
    final linked = _setting(SettingKey.aniListToken,'').isNotEmpty;
    final user = _setting(SettingKey.aniListUserId,'');
    return SettingsSection(
        icon: fluent.FluentIcons.sync,
        androidIcon: Icons.sync,
        content: Column(
          children: [
            SettingsTile(
              icon: ClipRRect(borderRadius:BorderRadius.circular(7),
                child:Image.asset('assets/icon/anilist.jpg',width:34,height:34)),
              title:'AniList',
              buildSubtitle:()=>linked
                  ? _t('Cuenta vinculada','Linked account') + (user.isEmpty ? '' : ' · #$user')
                  : _t('Autoriza desde AniList para sincronizar tu lista y progreso.',
                      'Authorize with AniList to sync your list and progress.'),
              trailing:Text(linked ? _t('Desvincular','Unlink') : _t('Vincular','Link')),
              onTap:_toggleAniList,
            ),
            if (JiruHubStorage.credentialPending(SettingKey.aniListToken))
              _keyringNotice(SettingKey.aniListToken),
            SettingsSwitchTile(
              title: 'settings.auto-tracking'.i18n,
              buildSubtitle: () => 'settings.auto-tracking-subtitle'.i18n,
              buildValue: () {
                return _setting(SettingKey.autoTracking,true);
              },
              onChanged: (value) => JiruHubStorage.setSetting(SettingKey.autoTracking,value),
            ),
            const SizedBox(height: 10),
            SettingsTile(
              isCard: true,
              title: _t('Abrir mi lista de AniList','Open my AniList list'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                if (!Platform.isAndroid) {
                  router.push('/settings/anilist');
                } else {
                  Get.to<void>(() => const AniListTrackingPage());
                }
              },
            ),
          ],
        ),
        title: _t('Cuentas vinculadas','Linked accounts'),
        subTitle: _t('Puedes explorar el catálogo sin vincular una cuenta.',
            'Browse the catalog without linking an account.'),
      );
  }

  Widget _keyringNotice(String key) => SettingsTile(
    title:_t('Revisa el llavero del sistema','Check the system keyring'),
    buildSubtitle:()=>_t('No se pudo comprobar el almacenamiento seguro. El acceso nuevo solo dura esta sesión. Desbloquea el llavero y reinicia Eri.',
      'Secure storage could not be verified. New sign-ins only last for this session. Unlock the keyring and restart Eri.'),
    onTap: () async {
      if (key == SettingKey.aniListToken) {
        await JiruHubStorage.saveAniListSession('',userId:'');
        if (Get.isRegistered<TrackingPageController>()) {
          Get.find<TrackingPageController>().anilistIsLogin.value=false;
        }
      } else {
        await JiruHubStorage.setSetting(key,'');
        HeroTmdbArtwork.clear();
      }
      if(mounted) setState(() {});
    },
    trailing:Text(_t('Olvidar','Forget')),
  );

  Widget _networkSection()=>SettingsSection(
        content: Column(
          children: [
            SettingsRadiosTile<int>(
              title: 'settings.discover-concurrency'.i18n,
              buildSubtitle: () => 'settings.discover-concurrency-subtitle'.i18n,
              itemNameValue: const {'3': 3, '5': 5, '6': 6},
              buildGroupValue: () => _setting(SettingKey.discoverConcurrency, 5),
              applyValue: (value) async {
                await JiruHubStorage.setSetting(SettingKey.discoverConcurrency, value);
                MiruRequest.refreshConcurrency();
              },
            ),
            SettingsSwitchTile(
              title: 'settings.discover-preconnect'.i18n,
              buildSubtitle: () => 'settings.discover-preconnect-subtitle'.i18n,
              buildValue: () => _setting(SettingKey.discoverPreconnect, false),
              onChanged: (value) => JiruHubStorage.setSetting(SettingKey.discoverPreconnect, value),
            ),
            // UA
            SettingsIntpuTile(
              title: 'settings.network-ua'.i18n,
              buildSubtitle: () {
                if (!Platform.isAndroid) {
                  return 'settings.network-ua-subtitle'.i18n;
                }
                return _userAgent();
              },
              validator:(value)=>value.trim().isEmpty||value.contains(RegExp(r'[\r\n]'))?'settings.invalid-user-agent'.i18n:null,
              onChanged: (value) => JiruHubStorage.setUASetting(value.trim()),
              buildText: () {
                return _userAgent();
              },
            ),
            SettingsRadiosTile<String>(
              title: 'settings.proxy-type'.i18n,
              itemNameValue: {
                'settings.proxy-type-direct'.i18n: 'DIRECT',
                'settings.proxy-type-socks5'.i18n: 'SOCKS5',
                'settings.proxy-type-socks4'.i18n: 'SOCKS4',
                'settings.proxy-type-http'.i18n: 'PROXY',
              },
              buildSubtitle: () => [
                'settings.proxy-type-subtitle'.i18n,'settings.proxy-address-first'.i18n,
                if(_setting(SettingKey.proxyType,'DIRECT')!='DIRECT'&&SettingsValidation.proxyAddress(_setting(SettingKey.proxy,''))==null)
                  'settings.proxy-invalid-active'.i18n,
              ].join('\n'),
              applyValue: (value) async {
                if(value!='DIRECT'&&SettingsValidation.proxyAddress(_setting(SettingKey.proxy,''))==null)throw const FormatException('Invalid proxy');
                await JiruHubStorage.setSetting(SettingKey.proxyType,value);
                MiruRequest.refreshProxy();
              },
              buildGroupValue: () {
                return _setting(SettingKey.proxyType,'DIRECT');
              },
            ),
            const SizedBox(height: 10),
            SettingsIntpuTile(
              title: 'settings.proxy'.i18n,
              buildSubtitle: () => 'settings.proxy-subtitle'.i18n,
              validator:(value)=>(value.trim().isEmpty&&_setting(SettingKey.proxyType,'DIRECT')=='DIRECT')||SettingsValidation.proxyAddress(value)!=null?null:'settings.invalid-proxy'.i18n,
              onChanged: (value) async {
                await JiruHubStorage.setSetting(SettingKey.proxy,value.trim());
                MiruRequest.refreshProxy();
              },
              buildText: () {
                return _setting(SettingKey.proxy,'');
              },
            ),
          ],
        ),
        title: "settings.network".i18n,
        subTitle: "settings.network-subtitle".i18n,
        icon: fluent.FluentIcons.globe,
        androidIcon: Icons.network_wifi,
      );
  Widget _logsSection()=>SettingsSection(
        title: "settings.log".i18n,
        subTitle: 'settings.log-subtitle'.i18n,
        androidIcon: Icons.report,
        icon: fluent.FluentIcons.report_alert,
        content: Column(
          children: [
            SettingsSwitchTile(
              title: 'settings.save-log'.i18n,
              buildSubtitle: () => 'settings.save-log-subtitle'.i18n,
              buildValue: () {
                return _setting(SettingKey.saveLog,true);
              },
              onChanged: (value) async {
                await JiruHubStorage.setSetting(SettingKey.saveLog,value);
                if(!value)await MiruLog.flush();
              },
            ),
            const SizedBox(height: 10),
            // 导出日志
            SettingsTile(
              title: 'settings.export-log'.i18n,
              buildSubtitle: () => 'settings.export-log-subtitle'.i18n,
              trailing: PlatformWidget(
                androidWidget: TextButton(
                  onPressed: _exportingLogs?null:_exportLogs,
                  child: Text('common.export'.i18n),
                ),
                desktopWidget: fluent.FilledButton(
                  onPressed: _exportingLogs?null:_exportLogs,
                  child: Text('common.export'.i18n),
                ),
              ),
            ),
          ],
        ),
      );
  Widget _aboutSection()=>SettingsSection(
        leading: Image(
          image: AssetImage(Platform.isLinux || Platform.isWindows
              ? 'assets/icon/sameeri.png'
              : 'assets/icon/logo.png'),
          width: 24,
          height: 24,
        ),
        title: "サメeri",
        subTitle: "AGPL-3.0 License",
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText('settings.app-description'.i18n),
            const SizedBox(height: 20),
            Text(
              'settings.links'.i18n,
            ),
            const SizedBox(height: 8),
            Wrap(
              children: [
                for(final link in c.links.entries)
                  PlatformTextButton(onPressed:()=>_openLink(Uri.parse(link.value)),child:Text(link.key)), 
              ],
            ),
            const SizedBox(height: 10),
            Text(
              'settings.contributors'.i18n,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 10,
              children: [
                for(final contributor in c.contributors.entries)
                  PlatformTextButton(onPressed:()=>_openLink(Uri.parse(contributor.value)),child:Text(contributor.key)), 
              ],
            ),
          ],
        ),
      );

  Future<void> _sharedTmdb() async {
    if (_checkingTmdb) return;
    final old = _setting(SettingKey.tmdbKey,'');
    setState(() { _checkingTmdb = true; _tmdbStatus = null; });
    try {
      if (old.isNotEmpty) {
        await _saveTmdbCredential('');
        return;
      }
      final result = await TmdbApi.checkCredential(TmdbCredential.managed);
      if (!mounted || old != _setting(SettingKey.tmdbKey,'')) return;
      if (result == TmdbCredentialCheck.accepted) {
        await _saveTmdbCredential(TmdbCredential.managed);
      } else {
        _tmdbStatus = _t('El servicio de Eri no está disponible. Puedes seguir usando el catálogo sin TMDB.',
            'Eri service unavailable. You can continue browsing without TMDB.');
      }
    } finally {
      if (mounted) setState(() => _checkingTmdb = false);
    }
  }

  Widget _metadataAccount() {
    final value = _setting(SettingKey.tmdbKey,'');
    final managed = value == TmdbCredential.managed;
    final locked = value.isEmpty && JiruHubStorage.credentialPending(SettingKey.tmdbKey);
    return SettingsSection(icon:Icons.movie_filter_outlined,
      title:_t('Metadatos opcionales','Optional metadata'),
      subTitle:_t('AniList y Jikan funcionan sin clave personal según tus permisos de catálogo.',
          'AniList and Jikan work without a personal key according to your catalog permissions.'),
      content:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        SettingsTile(
          title:managed ? 'TMDB · Eri' : value.isNotEmpty ? _t('TMDB · Personal','TMDB · Personal') : 'TMDB',
          buildSubtitle:()=>_checkingTmdb ? 'settings.checking'.i18n :
              _tmdbStatus ?? (value.isNotEmpty && !managed
                  ? _t('Conexión directa con tu credencial.','Direct connection with your credential.')
                  : _t('Al activar, Eri y TMDB reciben consultas de títulos, idioma e identificadores. No necesitas una cuenta de TMDB.',
                    'When enabled, Eri and TMDB receive title searches, language and identifiers. No TMDB account required.')),
          trailing:locked ? const Icon(Icons.lock_outline) :
              Text(value.isNotEmpty ? _t('Desactivar','Disable') : _t('Usar Eri','Use Eri')),
          onTap:_checkingTmdb || locked ? null : _sharedTmdb,
        ),
        if (JiruHubStorage.credentialPending(SettingKey.tmdbKey)) _keyringNotice(SettingKey.tmdbKey),
        Material(type:MaterialType.transparency,child:ExpansionTile(
          title:Text(_t('Avanzado','Advanced')),
          children:[
                  SettingsIntpuTile(
              title:_t('Usar credencial personal','Use a personal credential'),
              validator:(s) => s.trim().isEmpty || (s.trim() != TmdbCredential.managed && TmdbCredential.parse(s) != null)
                ? null : _t('Revisa la clave o el token de lectura.','Check the key or read token.'),
              buildSubtitle: () => 'settings.tmdb-key-subtitle'.i18n,
              obscureText: true,
              onChanged: _saveTmdbCredential,enabled:!_checkingTmdb && !locked,
              buildText: () =>
                  managed ? '' : value,
            ),
            if (value.isNotEmpty && !managed) SettingsTile(
              title: _t('Conexión con TMDB','TMDB connection'),
              buildSubtitle: () => _checkingTmdb
                  ? 'settings.checking'.i18n
                  : _tmdbStatus ?? _t('Comprueba la credencial guardada.','Verify the saved credential.'),
              trailing: Platform.isAndroid
                  ? TextButton(
                      onPressed: _checkingTmdb ? null : _checkTmdbCredential,
                      child: Text('settings.check'.i18n),
                    )
                  : fluent.Button(
                      onPressed: _checkingTmdb ? null : _checkTmdbCredential,
                      child: Text('settings.check'.i18n),
                    ),
            ),

          ],
        )),
      SettingsTile(title:_t('Créditos de TMDB','TMDB attribution'),
        buildSubtitle:()=> 'This product uses the TMDB API but is not endorsed or certified by TMDB.',
        onTap:()=>_openLink(Uri.parse('https://www.themoviedb.org'))),
      ]),
    );
  }

  Widget _credentialsSection()=>SettingsSection(icon:Icons.key_outlined,
    title:'settings.metadata-services'.i18n,subTitle:'IMDb · AnimeThemes',
    content:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      SettingsTile(title:'detail.music-attribution'.i18n,
        buildSubtitle:()=> 'settings.anime-themes-attribution'.i18n,
        onTap:()=>_openLink(Uri.parse('https://animethemes.moe'))),
      SettingsTile(title:_t('Importar valoraciones IMDb autorizadas','Import authorized IMDb ratings'),
        buildSubtitle:()=>_t('Uso personal. Importa un JSON con correspondencias verificadas de AniList e IMDb.',
          'Personal use. Import JSON with verified AniList and IMDb mappings.')+' '+ImdbRatingProvider.attribution,
        trailing:const Icon(Icons.file_open),onTap:_importRatings),
      SettingsTile(title:_t('Eliminar valoraciones IMDb locales','Remove local IMDb ratings'),
        buildSubtitle:()=>_t('Vuelve a utilizar exclusivamente valoraciones de AniList.','Use AniList ratings exclusively again.'),
        onTap:()async{
          if(!await _confirm('common.delete'.i18n,_t('Solo se eliminan las valoraciones importadas.','Only imported ratings will be deleted.')))return;
          await JiruHubStorage.setSetting(SettingKey.homeImdbRatings,<int,double>{});
          _notice('common.save-success'.i18n);
        }),
    ]));

  Widget _homeSection()=>SettingsSection(icon:Icons.home_outlined,
    title:_t('Presentación de Inicio','Home appearance'),subTitle:_t('Rotación, animaciones y rendimiento','Rotation, animations and performance'),
    content:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      SettingsSwitchTile(title:_t('Rotación automática','Automatic rotation'),
        buildValue:()=>_setting(SettingKey.homeRotation,true),
        onChanged:(v)=>JiruHubStorage.setSetting(SettingKey.homeRotation,v)),
      SettingsRadiosTile<int>(title:_t('Tiempo entre imágenes','Time between images'),
        enabled:_setting(SettingKey.homeRotation,true),
        itemNameValue:{for(final n in [8,12,20])'$n s':n},
        buildGroupValue:()=>_setting(SettingKey.homeRotationSeconds,12),
        applyValue:(v)=>JiruHubStorage.setSetting(SettingKey.homeRotationSeconds,v)),
      SettingsSwitchTile(title:_t('Animaciones (Inicio y Buscar)','Animations (Home and Search)'),
        buildValue:()=>_setting(SettingKey.homeAnimations,true),
        onChanged:(v)=>JiruHubStorage.setSetting(SettingKey.homeAnimations,v)),
      SettingsRadiosTile<String>(title:_t('Perfil de rendimiento (Inicio y Buscar)','Performance profile (Home and Search)'),
        itemNameValue:{_t('Económico','Economy'):'economy',_t('Equilibrado','Balanced'):'balanced',_t('Cinematográfico','Cinematic'):'cinematic'},
        buildGroupValue:()=>HomePerformanceProfile.parse(JiruHubStorage.getSetting(SettingKey.homePerformanceProfile)).name,
        applyValue:(v)=>JiruHubStorage.setSetting(SettingKey.homePerformanceProfile,v)),
      SettingsRadiosTile<int>(title:_t('Cantidad de recomendaciones','Number of recommendations'),
        itemNameValue:const {'3':3,'6':6,'8':8},
        buildGroupValue:()=>_setting(SettingKey.homeRecommendationCount,6),
        applyValue:(v)=>JiruHubStorage.setSetting(SettingKey.homeRecommendationCount,v)),
    ]));
  Widget _previewSection(){
    const defaultAudio = HomeTrailerAudio();
    final audio = JiruHubStorage.trailerAudio;
    final prefs=HomeMediaPreferences(autoplay:JiruHubStorage.homeAutoplay,
      youtube:_setting(SettingKey.homeYouTubePreview,false),
      profile:HomePerformanceProfile.parse(JiruHubStorage.getSetting(SettingKey.homePerformanceProfile)),
      seconds:HomeMediaPreferences.parseSeconds(JiruHubStorage.getSetting(SettingKey.homePreviewSeconds)),
      fullPreview:_setting(SettingKey.homeFullPreview,false));
    return SettingsSection(icon:Icons.ondemand_video,title:_t('Avances de vídeo','Video previews'),
      subTitle:_t('Reproducción y duración','Playback and duration'),
      content:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        SettingsSwitchTile(title:_t('Reproducción automática en Inicio','Autoplay on Home'),
          enabled:prefs.profile.autoplay,buildValue:()=>JiruHubStorage.homeAutoplay,
          buildSubtitle:()=>prefs.profile.autoplay?_t('Inicia los avances de YouTube al mostrar una recomendación. Si el navegador bloquea el sonido, el avance empieza silenciado.',
              'Start YouTube previews when a recommendation appears. If the browser blocks sound, previews start muted.'):
            _t('El perfil económico desactiva los reproductores integrados.','Economy mode disables embedded players.'),
          onChanged:(v)=>JiruHubStorage.setSetting(SettingKey.homeAutoplay,v)),
        SettingsSwitchTile(
          title:_t('Reproducción automática en las fichas','Autoplay on anime details'),
          enabled:prefs.profile.autoplay,
          buildValue:()=>JiruHubStorage.detailAutoplay,
          buildSubtitle:()=>_t('Inicia el avance al abrir la ficha de un anime.',
            'Start the trailer when opening an anime detail page.'),
          onChanged:(v)=>JiruHubStorage.setSetting(SettingKey.detailAutoplay,v)),
        SettingsSwitchTile(
          title:_t('Sonido de los avances','Trailer sound'),
          buildValue:()=>JiruHubStorage.trailerAudio.soundEnabled,
          buildSubtitle:()=>_t('Se aplica a Inicio y a las fichas. Recordamos el volumen que elijas en el reproductor.',
            'Applies to Home and anime details. The player remembers your volume.'),
          onChanged:JiruHubStorage.setTrailerSound),
        SettingsSwitchTile(title:_t('Reproductor integrado de YouTube','Embedded YouTube player'),
          buildSubtitle:()=>embeddedYouTubeAvailable?_t('Permitir conexiones con YouTube para avances integrados.','Allow YouTube connections for embedded previews.'):
            _t('El permiso se guarda, pero la integración nativa no está disponible en esta configuración.','Permission is saved, but native integration is unavailable in this configuration.'),
          buildValue:()=>_setting(SettingKey.homeYouTubePreview,false),
          onChanged:(v)=>JiruHubStorage.setSetting(SettingKey.homeYouTubePreview,v)),
        SettingsSwitchTile(title:_t('Reproducir el avance completo','Play full trailer'),
          enabled:prefs.profile.autoplay,
          buildValue:()=>_setting(SettingKey.homeFullPreview,false),
          onChanged:(v)=>JiruHubStorage.setSetting(SettingKey.homeFullPreview,v)),
        SettingsRadiosTile<int>(title:_t('Duración máxima del avance','Maximum preview duration'),
          enabled:prefs.profile.autoplay && !prefs.fullPreview,
          itemNameValue:{_t('Según perfil','Profile default'):0,for(final n in [10,15,20,30])'$n s':n},
          buildGroupValue:()=>HomeMediaPreferences.parseSeconds(JiruHubStorage.getSetting(SettingKey.homePreviewSeconds)),
          applyValue:(v)=>JiruHubStorage.setSetting(SettingKey.homePreviewSeconds,v)),
        if (audio != defaultAudio)
          SettingsTile(
            title:_t('Restablecer sonido al 100 %','Reset sound to 100%'),
            onTap:()=>JiruHubStorage.setSetting(SettingKey.homeTrailerAudio,defaultAudio.toMap()),
          ),
        Text(!prefs.profile.autoplay?_t('Perfil económico: sin avances integrados.','Economy: no embedded previews.'):
          '${prefs.automatic?_t("Inicio automático","Autoplay on Home"):_t("Inicio manual","Manual playback on Home")} · '
          '${prefs.fullPreview?_t("Avance completo","Full trailer"):"${prefs.limit.inSeconds} s"} · '
          '${!audio.soundEnabled?_t("Silenciado","Muted"):_t("Volumen inicial ${audio.volume} %","Starting volume ${audio.volume}%")}',
          style:Theme.of(context).textTheme.bodySmall),
      ]));
  }
  Widget _catalogPermissions()=>SettingsSection(icon:Icons.layers_outlined,
    title:'settings.catalog-privacy'.i18n,subTitle:'settings.catalog-privacy-description'.i18n,
    content:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      SettingsSwitchTile(title:'search.unified-engine'.i18n,
        buildSubtitle:()=> 'search.unified-engine-explanation'.i18n+' '+_t(
          'Para los avances se consultan AniList y Jikan. Para las miniaturas se envían los identificadores del anime a Kitsu y Ani.zip.',
          'Previews use AniList and Jikan. Episode thumbnails use the anime identifiers on Kitsu and Ani.zip.'),
        buildValue:()=>AnimeDiscovery.metadataEnabled,
        onChanged:(value)async{await AnimeDiscovery.setMetadataEnabled(value);if(!value)HeroTmdbArtwork.clear();}),
      SettingsSwitchTile(title:'search.metadata-opt-in'.i18n,
        buildSubtitle:()=> 'search.metadata-explanation'.i18n,
        buildValue:()=>AnimeDiscovery.discoverMetadataEnabled,
        onChanged:(v)=>JiruHubStorage.setSetting(SettingKey.discoverOnlineMetadata,v)),
      SettingsSwitchTile(title:'settings.anime-themes'.i18n,
        buildSubtitle:()=> 'settings.anime-themes-description'.i18n,
        buildValue:()=>AnimeThemesProvider.enabled,
        onChanged:AnimeThemesProvider.setEnabled),
      SettingsSwitchTile(title:_t('Catálogo y recomendaciones en línea','Online catalog and recommendations'),
        buildSubtitle:()=>_t(
          'Muestra estrenos y tendencias, y consulta recomendaciones para hasta cinco títulos representativos. AniList puede recibir hasta veinte nombres del historial y la biblioteca para identificarlos, metadatos de IDs conocidos y hasta tres géneros o etiquetas derivados de tus gustos. Las notas, el progreso y los contadores de clics permanecen en el dispositivo. Al desactivar, Para ti usa solo el catálogo local y se eliminan los datos adicionales de reproducción.',
          'Shows releases and trends, and looks up recommendations for up to five representative titles. AniList may receive up to twenty titles from history and library for identification, known media IDs, and up to three genres or tags derived from your interests. Ratings, progress and click counters stay on-device. Turning it off uses only local recommendations and removes additional playback activity data.'),
        buildValue:()=>AnimeDiscovery.enabled,
        onChanged:(value)async{await AnimeDiscovery.setEnabled(value);if(!value){HeroTmdbArtwork.clear();RecommendationDiagnostics.clear();}}),
      SettingsSwitchTile(title:_t('Imágenes de TMDB','TMDB images'),
        buildSubtitle:()=>_t('Usa la conexión de TMDB de Cuentas vinculadas. Las sinopsis en español también requieren el permiso de catálogo.',
          'Uses TMDB from Linked accounts. Spanish descriptions also require catalog permission.'),
        buildValue:()=>HeroTmdbArtwork.enabled,
        onChanged:(value)async{await JiruHubStorage.setSetting(SettingKey.homeTmdbArtwork,value);HeroTmdbArtwork.clear();}),
      SettingsTile(title:_t('Restablecer preferencias de recomendaciones','Reset recommendation preferences'),
        buildSubtitle:()=>_t('Elimina votos, títulos ocultos y datos adicionales de actividad; conserva biblioteca e historial.',
          'Removes votes, hidden titles and additional activity data; preserves library and history.'),
        onTap:()async{
          if(!await _confirm(_t('Restablecer recomendaciones','Reset recommendations'),_t('Se eliminarán tus preferencias aprendidas.','Your learned preferences will be deleted.')))return;
          await Future.wait<void>([PlaybackTasteStore.clear(),
            RecommendationInteractionStore.clear(),
            RecommendationPresentationCache.clear(),
            if(JiruHubStorage.homeActivity!=null)JiruHubStorage.homeActivity!.clearMap(HomeActivityStore.feedbackKey)]);
          RecommendationDiagnostics.clear();
          _notice('common.save-success'.i18n);
        }),
    ]));

  Widget _downloadSection(){
    unawaited(episodeDownloads.initialize());
    return SettingsSection(icon:Icons.download_outlined,
    title:'settings.downloads'.i18n,subTitle:'settings.downloads-description'.i18n,
    content:AnimatedBuilder(animation:episodeDownloads,builder:(context,_){
      final manager=episodeDownloads;
      return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        SettingsTile(title:_t('Almacenamiento de episodios','Episode storage'),
          buildSubtitle:()=>manager.ready?'${downloadSize(manager.totalBytes)} / ${downloadSize(manager.quotaBytes)}':
            _t('Almacenamiento aún no disponible.','Storage not ready yet.')),
        if(manager.folder!=null)SelectableText(manager.folder!,style:Theme.of(context).textTheme.bodySmall),
        SettingsTile(title:'settings.manage-downloads'.i18n,
          buildSubtitle:()=> 'settings.manage-downloads-description'.i18n,
          onTap:(){
            if(Platform.isAndroid)Get.find<MainController>().changeTab(4);
            else router.go('/downloads');
          }),
        if(manager.folder!=null&&!Platform.isAndroid)
          SettingsTile(title:_t('Abrir carpeta','Open folder'),onTap:()=>_openLink(Uri.directory(manager.folder!))),
      ]);
    }));
  }
  Future<void> _showRecommendationEvaluation() async {
    final snapshot = RecommendationDiagnostics.current.value;
    if (snapshot == null) {
      _notice(_t('Abre Inicio para preparar el perfil local y después vuelve a evaluar.',
        'Open Home to prepare the local profile, then evaluate again.'));
      return;
    }
    final report = snapshot.evaluate();
    Map<dynamic, dynamic> interactions;
    try { interactions = await RecommendationInteractionStore.read(); }
    catch (_) { interactions = {}; }
    if (!mounted) return;
    Widget content() => ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .65),
      child: SingleChildScrollView(child: RecommendationEvaluationView(
        snapshot: snapshot, report: report, interactions: interactions, spanish: _spanish)),
    );
    final title = _t('Evaluación local de recomendaciones', 'Local recommendation evaluation');
    if (Platform.isAndroid) {
      await showDialog<void>(context: context, builder: (dialogContext) => AlertDialog(
        title: Text(title), content: content(), actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(_t('Cerrar', 'Close'))),
        ],
      ));
    } else {
      await fluent.showDialog<void>(context: context, builder: (dialogContext) => fluent.ContentDialog(
        constraints: const BoxConstraints(maxWidth: 780),
        title: Text(title), content: content(), actions: [
          fluent.Button(onPressed: () => Navigator.pop(dialogContext), child: Text(_t('Cerrar', 'Close'))),
        ],
      ));
    }
  }

  Widget _recommendationDiagnosticsSection() => SettingsSection(
    icon: Icons.insights_outlined,
    title: _t('Recomendaciones', 'Recommendations'),
    subTitle: _t('Medición local del perfil y las recomendaciones', 'Local profile and recommendation measurements'),
    content: ValueListenableBuilder(valueListenable: RecommendationDiagnostics.current,
      builder: (context, snapshot, _) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SettingsTile(title: _t('Títulos reconocidos', 'Recognized titles'),
          buildSubtitle: () => snapshot == null
            ? _t('Abre Inicio para preparar el perfil.', 'Open Home to prepare the profile.')
            : '${snapshot.recognizedTitles} / ${snapshot.totalTitles}'),
        SettingsTile(title: _t('Evaluar con mis valoraciones', 'Evaluate using my ratings'),
          buildSubtitle: () => _t('Compara Hit@10 y nDCG@10 con el catálogo actual, sin enviar tus notas ni tu historial.',
            'Compare Hit@10 and nDCG@10 using the current catalog without uploading your ratings or history.'),
          trailing: const Icon(Icons.analytics_outlined), onTap: _showRecommendationEvaluation),
        SettingsTile(title: _t('Borrar contadores de clics', 'Clear click counters'),
          buildSubtitle: () => _t('Borra solo las estadísticas agregadas de interacción con recomendaciones.',
            'Clear only aggregate recommendation interaction counters.'),
          onTap: () async {
            await RecommendationInteractionStore.clear();
            _notice('common.save-success'.i18n);
          }),
      ])),
  );

  Widget _debugSection()=>SettingsSection(icon:Icons.bug_report_outlined,
    title:'settings.extension-log'.i18n,subTitle:'settings.extension-log-subtitle'.i18n,
    content:Obx((){
      final open=c.extensionLogWindowId.value!=-1;
      return SettingsSwitchTile(title:_t('Ventana de depuración','Debug window'),
        buildValue:()=>open,onChanged:c.toggleExtensionLogWindow);
    }));
  Widget _updateSection()=>SettingsSection(icon:Icons.system_update_outlined,
    title:'settings.upgrade'.i18n,
    subTitle:FlutterI18n.translate(context,'settings.upgrade-subtitle',translationParams:{'version':packageInfo.version}),
    content:SettingsTile(title:'settings.upgrade-training'.i18n,
      buildSubtitle:()=>_checkingUpdate?'settings.checking'.i18n:'settings.check-updates-description'.i18n,
      trailing:PlatformFilledButton(onPressed:_checkingUpdate?null:_checkUpdate,
        child:Text(_checkingUpdate?'settings.checking'.i18n:'settings.check'.i18n))));

  List<SettingsCategory> _categories()=>[
    SettingsCategory('general','settings.general'.i18n,Icons.settings_outlined,()=>[_generalSection(),_updateSection()]),
    SettingsCategory('profiles',_t('Perfiles','Profiles'),Icons.people_outline,()=>[ProfileSettings(es:_spanish)]),
    SettingsCategory('community',_t('Comunidad','Community'),Icons.group_add_outlined,()=>[CommunitySettings(es:_spanish)]),
    if(!Platform.isAndroid)SettingsCategory('home','common.home'.i18n,Icons.home_outlined,()=>[_homeSection(),_previewSection()]),
    SettingsCategory('catalog','settings.catalog-category'.i18n,Icons.layers_outlined,()=>[_catalogPermissions(),_sourceQualitySettings(),_credentialsSection()]),
    SettingsCategory('account',_t('Cuentas vinculadas','Linked accounts'),Icons.account_circle_outlined,()=>[
      _trackingSection(),
      CommunitySettings(es:_spanish,accountOnly:true),
      _metadataAccount(),
      if (DiscordPlayback.supported) _discordSection(),
    ]),
    SettingsCategory('playback','settings.playback-category'.i18n,Icons.play_circle_outline,()=>[_videoSection(),_readerSection()]),
    SettingsCategory('storage','settings.storage-category'.i18n,Icons.folder_open_outlined,()=>[_downloadSection(),_offlineIdentitySettings(),_episodeCrosswalkSettings()]),
    SettingsCategory('network','settings.network-category'.i18n,Icons.language,()=>[_extensionsSection(),_networkSection()]),
    SettingsCategory('diagnostics','settings.diagnostics-category'.i18n,Icons.bug_report_outlined,()=>[_recommendationDiagnosticsSection(),_logsSection(),if(Platform.isLinux||Platform.isWindows)_debugSection()]),
    SettingsCategory('about','settings.about'.i18n,Icons.info_outline,()=>[_aboutSection()]),
  ];
  @override
  Widget build(BuildContext context){
    final content=StreamBuilder<BoxEvent>(
      stream: _changes, builder:(context,_)=>SettingsCategoryLayout(
        title:'common.settings'.i18n,description:'settings.page-description'.i18n,categories:_categories()));
    return Platform.isAndroid?Scaffold(body:SafeArea(child:content)):content;
  }
}
