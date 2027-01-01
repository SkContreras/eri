import 'package:jiruhub/services/media/android_home_preview.dart';
import 'package:jiruhub/services/media/preview_recovery.dart';
import 'package:jiruhub/services/windows_vanguard.dart';
import 'package:jiruhub/edition.dart';
import 'appearance_settings.dart';
import 'desktop_player_picker.dart';
import 'restoration_dialog.dart';
import 'package:jiruhub/services/media/restoration_settings.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/views/widgets/settings/download_storage_summary.dart';
import 'package:jiruhub/controllers/tracking_page_controller.dart';
import 'package:jiruhub/data/providers/aniskip_provider.dart';
import 'package:jiruhub/data/providers/tmdb_credential.dart';
import 'package:jiruhub/views/dialogs/anilist_login_dialog.dart';
import 'package:jiruhub/views/dialogs/anime_themes_login_dialog.dart';
import 'package:jiruhub/data/services/anime_themes_sync.dart';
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
import 'package:jiruhub/services/media/episode_anime4k.dart';
import 'package:jiruhub/services/media/episode_render_mode.dart';
import 'package:jiruhub/data/providers/hero_tmdb_artwork.dart';
import 'package:jiruhub/data/providers/imdb_rating_provider.dart';
import 'package:jiruhub/models/home_performance_profile.dart';

import 'package:file_picker/file_picker.dart';
import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/data/providers/tmdb_provider.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/providers/anime_themes_provider.dart';
import 'package:jiruhub/data/services/offline_anime_database.dart';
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
import 'package:jiruhub/utils/windows_updater.dart';
import 'package:jiruhub/views/widgets/platform_widget.dart';
import 'package:share_plus/share_plus.dart';
import 'package:jiruhub/services/external_browser_service.dart';

part 'settings_categories.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, this.account = false, this.profiles = false});
  final bool profiles;
  final bool account;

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
    VanguardGuard.shared.addListener(_compatibilityChanged);
    c=Get.isRegistered<SettingsController>()?Get.find<SettingsController>():Get.put(SettingsController(),permanent:true);
  }

  void _compatibilityChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    VanguardGuard.shared.removeListener(_compatibilityChanged);
    super.dispose();
  }

  Widget _compatibilityNotice() => Padding(
    padding: const EdgeInsets.all(12),
    child: Text(_t(
      'Compatibilidad con Vanguard activa. El vídeo se reproduce por CPU. Los avances, el vídeo web integrado, Anime4K y las actualizaciones de Sameeri están en pausa. Se conservan tus preferencias.',
      'Vanguard compatibility is active. Video uses the CPU. Previews, embedded web video, Anime4K and Sameeri updates are paused. Your preferences are preserved.',
    )),
  );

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
        TmdbCredentialCheck.notConfigured || TmdbCredentialCheck.unavailable => 'No se pudo comprobar la credencial con TMDB.',
      };
    });
  }

  Widget _sourceQualitySettings() {
    final es = _spanish;
    final pref = UnifiedCatalogStore.preference(null);
    final sources = <String, String>{
      for (final e in ExtensionUtils.runtimes.entries)
        if (e.value.isAvailable &&
            e.value.extension.type == ExtensionType.bangumi &&
            !e.value.extension.nsfw &&
            SearchSourceAccess.canOpen(e.key))
          e.key: e.value.extension.name,
    };
    final chosen = pref.package != null && sources.containsKey(pref.package) ? pref.package : null;
    final sourceChoices = <String, String>{
      es ? 'Automática' : 'Automatic': '',
      for (final e in sources.entries) '${e.value} (${e.key})': e.key,
    };
    Future<void> save(SourcePreference value) async {
      await UnifiedCatalogStore.savePreference(null, value);
      final saved = UnifiedCatalogStore.preference(null);
      if (saved.mode != value.mode ||
          saved.package != value.package ||
          saved.audio != value.audio ||
          saved.edition != value.edition ||
          saved.recover != value.recover) {
        throw StateError('Preference not saved');
      }
      if (mounted) setState(() {});
    }

    return SettingsSection(
      icon: Icons.high_quality_outlined,
      title: _t('Fuente de episodios', 'Episode source'),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsRadiosTile<SourceMode>(
            title: es ? 'Cómo elegir una fuente' : 'Source selection',
            itemNameValue: {
              for (final m in SourceMode.values)
                if (chosen != null || m != SourceMode.manual && m != SourceMode.favorite)
                  'detail.catalog-mode-${m.name}'.i18n: m,
            },
            buildSubtitle: () => chosen == null
                ? _t(
                    'Selecciona una fuente preferida antes del modo manual o favorito.',
                    'Select a preferred source before manual or favorite mode.',
                  )
                : '',
            buildGroupValue: () => UnifiedCatalogStore.preference(null).mode,
            applyValue: (mode) async {
              final now = UnifiedCatalogStore.preference(null);
              await save(
                SourcePreference(
                  mode: mode,
                  package: chosen,
                  audio: now.audio,
                  edition: now.edition,
                  recover: now.recover,
                ),
              );
            },
          ),
          SettingsRadiosTile<String>(
            title: es ? 'Fuente preferida' : 'Preferred source',
            itemNameValue: sourceChoices,
            buildGroupValue: () => chosen ?? '',
            applyValue: (value) async {
              final now = UnifiedCatalogStore.preference(null);
              await save(
                SourcePreference(
                  mode:
                      value.isEmpty &&
                          (now.mode == SourceMode.manual || now.mode == SourceMode.favorite)
                      ? SourceMode.auto
                      : now.mode,
                  package: value.isEmpty ? null : value,
                  audio: now.audio,
                  edition: now.edition,
                  recover: now.recover,
                ),
              );
            },
          ),
          SettingsSwitchTile(
            key: const ValueKey('settings-extension-recovery'),
            title: _t('Probar otras extensiones automáticamente', 'Try other extensions automatically'),
            buildSubtitle: () => _t(
              'Si falla la reproducción, busca el mismo episodio en las extensiones activas antes de usar la web. El modo manual conserva la fuente elegida.',
              'If playback fails, try the same episode on enabled extensions before using the web. Manual mode keeps the selected source.',
            ),
            buildValue: () => UnifiedCatalogStore.preference(null).recover,
            onChanged: (value) async {
              final now = UnifiedCatalogStore.preference(null);
              await save(SourcePreference(
                mode: now.mode,
                package: now.package,
                audio: now.audio,
                edition: now.edition,
                recover: value,
              ));
            },
          ),
        ],
      ),
    );
  }

  Widget _qualityTools() {
    final es = _spanish;
    return SettingsSection(
      icon: Icons.analytics_outlined,
      title: _t('Medición de calidad', 'Quality measurements'),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsSwitchTile(
            title: es
                ? 'Comparar manifiestos antes de reproducir'
                : 'Compare manifests before playback',
            buildSubtitle: () => es
                ? 'Hasta tres extensiones compatibles y un presupuesto de nueve segundos. No descarga segmentos de video. Al desactivar se utiliza el historial y solo se resuelve la primera fuente.'
                : 'Up to three compatible extensions within nine seconds. No video segments downloaded. Off uses history and resolves only the first source.',
            buildValue: () => UnifiedCatalogStore.qualityProbeEnabled,
            onChanged: (value) async {
              await JiruHubStorage.settings.put(UnifiedCatalogStore.qualityProbeKey, value);
              if (mounted) setState(() {});
            },
          ),
          SettingsSwitchTile(
            title: es ? 'Aprender de la reproducción local' : 'Learn from local playback',
            buildSubtitle: () => es
                ? 'Registra resolución, tiempo de inicio, interrupciones y errores por versión y servidor. No envía datos a terceros. Las mediciones caducan a los 30 días.'
                : 'Records resolution, startup time, stalls and errors by version and server. No third-party telemetry. Measurements expire after 30 days.',
            buildValue: () => UnifiedCatalogStore.qualityLearningEnabled,
            onChanged: (value) async {
              await UnifiedCatalogStore.setQualityLearning(value);
              if (UnifiedCatalogStore.qualityLearningEnabled != value) {
                throw StateError('Preference not saved');
              }
              if (mounted) setState(() {});
            },
          ),
          SettingsTile(
            title: es ? 'Restablecer mediciones de calidad' : 'Reset quality measurements',
            buildSubtitle: () => es
                ? 'Solo elimina estadísticas de las fuentes. Conserva tu biblioteca, preferencias e historial de episodios.'
                : 'Removes only source statistics. Keeps your library, preferences and episode history.',
            onTap: () async {
              if (!await _confirm(
                _t('Restablecer mediciones', 'Reset measurements'),
                _t(
                  'Solo se eliminan estadísticas de fuentes.',
                  'Only source statistics will be removed.',
                ),
              )) {
                return;
              }
              await UnifiedCatalogStore.clearQuality();
              if (JiruHubStorage.settings.containsKey(UnifiedCatalogStore.qualityKey) ||
                  JiruHubStorage.settings.containsKey(UnifiedCatalogStore.legacyQualityKey)) {
                throw StateError('Reset failed');
              }
              _notice('common.save-success'.i18n);
            },
          ),
        ],
      ),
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
            Text(ready?'Manami ${state.version} · ${state.count} ${es?"registros":"records"} · $size MiB (JSONL)':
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
    if(mounted) {
      showPlatformSnackbar(context:context,content:content,title:error?'common.error'.i18n:'',
        severity:error?fluent.InfoBarSeverity.error:fluent.InfoBarSeverity.success);
    }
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

  Widget _generalSection() => SettingsSection(
    icon: Icons.translate_rounded,
    title: _t('Interfaz', 'Interface'),
    content: Column(
      children: [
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
          applyValue: (value) async {
            await JiruHubStorage.setSetting(SettingKey.language, value);
            await I18nUtils.changeLanguage(value);
            if (mounted) setState(() {});
          },
          buildGroupValue: () {
            return _setting(SettingKey.language, 'en');
          },
        ),
        if (Platform.isAndroid)
          SettingsRadiosTile<String>(
            title: 'settings.theme'.i18n,
            itemNameValue: {
              _t('Eri · Como en escritorio', 'Eri · Desktop style'): 'eri',
              'settings.theme-system'.i18n: 'system',
              'settings.theme-light'.i18n: 'light',
              'settings.theme-dark'.i18n: 'dark',
              'settings.theme-black'.i18n: 'black',
            },
            buildSubtitle: () => 'settings.theme-subtitle'.i18n,
            applyValue: (value) => Get.find<ApplicationController>().changeTheme(value),
            buildGroupValue: () {
              return Get.find<ApplicationController>().mobileTheme;
            },
          ),
      ],
    ),
  );

  Widget _extensionsSection()=>SettingsSection(
        icon: Icons.extension_outlined,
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

  Widget _videoSection() => SettingsSection(
    icon: Icons.play_circle_outline_rounded,
    title: 'settings.video-player'.i18n,
    content: Platform.isWindows || Platform.isLinux
        ? DesktopPlayerPicker(
            es: _spanish,
            selected: () => _setting(SettingKey.videoPlayer, 'built-in'),
            save: (value) => JiruHubStorage.setSetting(SettingKey.videoPlayer, value),
          )
        : SettingsRadiosTile<String>(
      title: 'settings.external-player'.i18n,
      itemNameValue: {
        'settings.external-player-builtin'.i18n: 'built-in',
        'VLC': 'vlc',
        if (Platform.isAndroid) _t('Otro', 'Other'): 'other',
        if (!Platform.isAndroid) 'PotPlayer': 'potplayer',
      },
      applyValue: (value) => JiruHubStorage.setSetting(SettingKey.videoPlayer, value),
      buildGroupValue: () {
        return _setting(SettingKey.videoPlayer, 'built-in');
      },
    ),
  );

  Widget _playbackOptions() => SettingsSection(
    icon: Icons.skip_next_rounded,
    title: _t('Música y saltos de episodio', 'Music and episode skips'),
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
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
      ],
    ),
  );

  Widget _videoTools() => SettingsSection(
    icon: Icons.tune_rounded,
    title: _t('Motor de vídeo', 'Video engine'),
    content: Column(
      children: [
        if (Platform.isWindows)
          SettingsSwitchTile(
            key: const ValueKey('settings-vanguard-compatibility'),
            title: _t('Compatibilidad con Vanguard', 'Vanguard compatibility'),
            buildValue: () => VanguardGuard.shared.monitoring,
            buildSubtitle: () => _t(
              'Actívala solo si tienes problemas con Vanguard. Cuando se detecte, Eri usará la CPU y pausará las mejoras, los avances, el vídeo web y las actualizaciones. Vuelve a abrir el episodio después de cambiar esta opción.',
              'Enable only for issues with Vanguard. When detected, Eri uses the CPU and pauses enhancements, previews, web video and updates. Reopen the episode after changing this option.',
            ),
            onChanged: (enabled) async {
              await JiruHubStorage.setSetting(
                SettingKey.windowsVanguardCompatibility, enabled,
              );
              VanguardGuard.shared.configureForPlayback(enabled);
            },
          ),
        if (VanguardGuard.shared.protected) _compatibilityNotice(),
        if (Platform.isLinux || Platform.isWindows)
          SettingsRadiosTile<String>(
            title:
                (Platform.isLinux
                        ? 'settings.episode-acceleration-mode'
                        : 'settings.episode-render-mode')
                    .i18n,
            buildSubtitle: () =>
                (Platform.isLinux
                        ? 'settings.episode-acceleration-mode-subtitle'
                        : 'settings.episode-render-mode-subtitle')
                    .i18n,
            itemNameValue: {
              (Platform.isLinux
                          ? 'settings.episode-acceleration-auto'
                          : 'settings.episode-render-auto')
                      .i18n:
                  EpisodeRenderMode.auto.name,
              'settings.episode-render-hardware'.i18n: EpisodeRenderMode.hardware.name,
              'settings.episode-render-software'.i18n: EpisodeRenderMode.software.name,
            },
            buildGroupValue: () => EpisodeRenderMode.fromSetting(
              JiruHubStorage.getSetting(SettingKey.episodeRenderMode),
            ).name,
            applyValue: (value) => JiruHubStorage.setSetting(SettingKey.episodeRenderMode, value),
          ),
        if (Platform.isLinux || Platform.isWindows)
          SettingsRadiosTile<String>(
            key: const ValueKey('settings-episode-anime4k'),
            title: 'Anime4K',
            buildSubtitle: () => _t(
              'Al abrir un episodio, Eri mejora los contornos y degradados con la GPU. '
              'Adapta el escalado al espacio del vídeo y reduce la carga si pierde fluidez. '
              'Ultra SD llega a 4× en vídeos de hasta 480p. Usa el botón Comparar para ver el original.',
              'When opening an episode, Eri improves lines and gradients with the GPU. '
              'Scaling follows the video area and quality adapts to keep playback smooth. '
              'Ultra SD reaches 4× for sources up to 480p. Use Compare to see the original.',
            ),
            itemNameValue: {
              _t('Desactivado', 'Off'): EpisodeAnime4K.off.name,
              _t('Ligero · solo restaurar', 'Light · restore only'): EpisodeAnime4K.light.name,
              _t('Equilibrado · hasta 2×', 'Balanced · up to 2×'): EpisodeAnime4K.balanced.name,
              _t('Alta calidad · hasta 2×', 'High quality · up to 2×'): EpisodeAnime4K.high.name,
              _t('Ultra · hasta 2×', 'Ultra · up to 2×'): EpisodeAnime4K.ultra.name,
              _t('Ultra SD · hasta 4×', 'Ultra SD · up to 4×'): EpisodeAnime4K.ultraSd.name,
              _t('Anime clásico · hasta 576p', 'Classic anime · up to 576p'): EpisodeAnime4K.classic.name,
              if (!isStoreEdition)
                _t('Remaster IA · hasta 720p', 'AI remaster · up to 720p'): EpisodeAnime4K.remaster.name,
              _t('Personalizado', 'Custom'): EpisodeAnime4K.custom.name,
            },
            buildGroupValue: () => EpisodeAnime4K.fromSetting(
              JiruHubStorage.getSetting(SettingKey.episodeAnime4K),
            ).name,
            applyValue: (value) => JiruHubStorage.setSetting(SettingKey.episodeAnime4K, value),
          ),
        if (Platform.isLinux || Platform.isWindows)
          SettingsTile(
            key: const ValueKey('settings-episode-restoration'),
            title: _t('Restauración de vídeo', 'Video restoration'),
            buildSubtitle: () => isStoreEdition
                ? _t(
                    'Renderiza hasta 4K y ajusta el perfil Personalizado.',
                    'Render up to 4K and adjust the Custom profile.',
                  )
                : _t(
                    'Elige la modalidad de Remaster IA, renderiza hasta 4K y ajusta el perfil Personalizado.',
                    'Choose an AI remaster mode, render up to 4K and adjust the Custom profile.',
                  ),
            onTap: () async {
              final settings = await showDialog<RestorationSettings>(
                context: context,
                builder: (context) => RestorationDialog(
                  spanish: _spanish,
                  initial: RestorationSettings.fromSetting(
                    JiruHubStorage.getSetting(SettingKey.episodeRestoration),
                  ),
                ),
              );
              if (settings != null && mounted) {
                await JiruHubStorage.setSetting(SettingKey.episodeRestoration, settings.toMap());
              }
            },
          ),
        if (Platform.isLinux || Platform.isWindows)
          SettingsRadiosTile<String>(
            key: const ValueKey('settings-episode-video-detail'),
            title: _t('Detalle de vídeo', 'Video detail'),
            buildSubtitle: () => _t(
              'Para Alta calidad y Ultra, hasta 1440p a 30 fps. CfL mejora los bordes de color. '
              'El acabado usa SSIM al reducir o CAS a 2×. ArtCNN sustituye a Anime4K al ampliar '
              'más de 1,3×. Se aplica al abrir el reproductor.',
              'For High quality and Ultra, up to 1440p at 30 fps. CfL refines color edges. '
              'Finishing uses SSIM on reduction or CAS at 2×. ArtCNN replaces Anime4K '
              'above 1.3×. Applies when opening the player.',
            ),
            itemNameValue: {
              _t('Estándar', 'Standard'): EpisodeVideoDetail.standard.name,
              _t('Color · CfL', 'Color · CfL'): EpisodeVideoDetail.chroma.name,
              _t('Acabado · SSIM o CAS', 'Finish · SSIM or CAS'): EpisodeVideoDetail.perceptual.name,
              _t('Adaptativo · CfL y CAS solo a 2×', 'Adaptive · CfL with CAS only at 2×'): EpisodeVideoDetail.adaptive.name,
              'ArtCNN C4F16 · experimental': EpisodeVideoDetail.artCnn.name,
            },
            buildGroupValue: () => EpisodeVideoDetail.fromSetting(
              JiruHubStorage.getSetting(SettingKey.episodeVideoDetail),
            ).name,
            applyValue: (value) => JiruHubStorage.setSetting(SettingKey.episodeVideoDetail, value),
          ),
        SettingsTile(
          title: 'settings.bt-server'.i18n,
          buildSubtitle: () => "settings.bt-server-subtitle".i18n,
          trailing: PlatformWidget(
            androidWidget: TextButton(
              onPressed: () {
                showDialog<void>(
                  context: context,
                  barrierDismissible: false,
                  builder: (context) => const BTDialog(),
                );
              },
              child: Text('settings.bt-server-manager'.i18n),
            ),
            desktopWidget: fluent.FilledButton(
              onPressed: () {
                fluent.showDialog(
                  context: context,
                  barrierDismissible: false,
                  builder: (context) => const BTDialog(),
                );
              },
              child: Text('settings.bt-server-manager'.i18n),
            ),
          ),
        ),
      ],
    ),
  );

  Widget _shortcuts() => SettingsSection(
    icon: Icons.keyboard_rounded,
    title: "settings.skip-interval".i18n,
    subTitle: "settings.skip-interval-subtitle".i18n,
    content: Column(
      children: [
        _skipControl('I', SettingKey.keyI, 10),
        _skipControl('J', SettingKey.keyJ, -10),
        _skipControl('←', SettingKey.arrowLeft, -2),
        _skipControl('→', SettingKey.arrowRight, 2),
      ],
    ),
  );
  Widget _readerSection() => SettingsSection(
    icon: Icons.auto_stories_outlined,
    androidIcon: Icons.image,
    title: 'settings.comic-reader'.i18n,
    content: SettingsRadiosTile<String>(
      title: 'settings.default-reader-mode'.i18n,
      itemNameValue: {
        'comic-settings.standard'.i18n: 'standard',
        'comic-settings.right-to-left'.i18n: 'rightToLeft',
        'comic-settings.web-tonn'.i18n: 'webTonn',
      },
      buildSubtitle: () => 'settings.comic-reader-subtitle'.i18n,
      applyValue: (value) => JiruHubStorage.setSetting(SettingKey.readingMode, value),
      buildGroupValue: () => _setting(SettingKey.readingMode, 'standard'),
    ),
  );

  Widget _discordSection({bool application = false}) => SettingsSection(
    icon: Icons.sports_esports_outlined,
    title: application
        ? _t('Aplicación de Discord', 'Discord application')
        : _t('Compartir lo que veo', 'Share what I watch'),
    content: DiscordSettings(
      panel: application ? DiscordPanel.application : DiscordPanel.sharing,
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
    final linked = _setting(SettingKey.aniListToken, '').isNotEmpty;
    return SettingsSection(
      icon: Icons.sync_rounded,
      androidIcon: Icons.sync,
      content: Column(
        children: [
          SettingsTile(
            icon: ClipRRect(
              borderRadius: BorderRadius.circular(7),
              child: Image.asset('assets/icon/anilist.jpg', width: 34, height: 34),
            ),
            title: 'AniList',
            buildSubtitle: () => linked
                ? _t('Cuenta vinculada', 'Linked account')
                : _t(
                    'Vincula tu cuenta para sincronizar tu lista y progreso.',
                    'Authorize with AniList to sync your list and progress.',
                  ),
            trailing: Text(linked ? _t('Desvincular', 'Unlink') : _t('Vincular', 'Link')),
            onTap: _toggleAniList,
          ),
          if (JiruHubStorage.credentialPending(SettingKey.aniListToken))
            _keyringNotice(SettingKey.aniListToken),
          if (linked) ...[
            SettingsSwitchTile(
              title: 'settings.auto-tracking'.i18n,
              buildSubtitle: () => 'settings.auto-tracking-subtitle'.i18n,
              buildValue: () {
                return _setting(SettingKey.autoTracking, true);
              },
              onChanged: (value) => JiruHubStorage.setSetting(SettingKey.autoTracking, value),
            ),
            SettingsTile(
              title: _t('Abrir mi lista de AniList', 'Open my AniList list'),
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
        ],
      ),
      title: _t('Lista y progreso', 'List and progress'),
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
              itemNameValue: isTvEdition ? const {'1': 1, '2': 2} : const {'3': 3, '5': 5, '6': 6},
              buildGroupValue: () => MiruRequest.discoveryLimit,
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
        icon: Icons.language_rounded,
        androidIcon: Icons.network_wifi,
      );
  Widget _logsSection()=>SettingsSection(
        title: "settings.log".i18n,
        subTitle: 'settings.log-subtitle'.i18n,
        androidIcon: Icons.report,
        icon: Icons.receipt_long_outlined,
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
        leading: Image.asset(
          'assets/icon/sameeri.png',
          width: 36,
          height: 36,
          cacheWidth: 144,
          excludeFromSemantics: true,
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
        _tmdbStatus = switch (result) {
          TmdbCredentialCheck.notConfigured => _t(
            'La conexión de Eri con TMDB no está habilitada. Puedes añadir una clave personal en Avanzado → Integraciones.',
            'TMDB access through Eri is not enabled. Add a personal key in Advanced → Integrations.'),
          TmdbCredentialCheck.rateLimited => _t(
            'Se alcanzó el límite de consultas de TMDB. Reintenta más tarde.',
            'TMDB request limit reached. Try again later.'),
          _ => _t('No se pudo conectar con TMDB. Comprueba tu conexión y vuelve a intentarlo.',
            'Could not connect to TMDB. Check your connection and try again.'),
        };
      }
    } finally {
      if (mounted) setState(() => _checkingTmdb = false);
    }
  }

  Widget _themesAccount() {
    final sync = AnimeThemesSync.shared;
    return ListenableBuilder(
      listenable: sync,
      builder: (context, _) => SettingsSection(
        icon: Icons.library_music_outlined,
        title: 'AnimeThemes',
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SettingsSwitchTile(
              title: _t('Permitir consultas a AnimeThemes', 'Allow AnimeThemes requests'),
              buildValue: () => AnimeThemesProvider.enabled,
              onChanged: AnimeThemesProvider.setEnabled,
            ),
            if (AnimeThemesProvider.enabled)
              TextButton(
                onPressed: sync.busy ? null : sync.account != null ? sync.disconnect : () =>
                    showDialog<void>(context: context, builder: (_) => AnimeThemesLoginDialog(sync: sync)),
                child: Text(sync.account == null ? _t('Vincular', 'Link') :
                  "${_t('Desvincular', 'Unlink')} · ${sync.account!.name}"),
              ),
          ],
        ),
      ),
    );
  }

  Widget _metadataAccount() {
    final value = _setting(SettingKey.tmdbKey, '');
    final managed = value == TmdbCredential.managed;
    final locked = value.isEmpty && JiruHubStorage.credentialPending(SettingKey.tmdbKey);
    return SettingsSection(
      icon: Icons.movie_filter_outlined,
      title: _t('Información de las series', 'Series information'),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsTile(
            title: managed
                ? 'TMDB · Eri'
                : value.isNotEmpty
                ? 'TMDB · Personal'
                : 'TMDB',
            buildSubtitle: () => _checkingTmdb
                ? 'settings.checking'.i18n
                : _tmdbStatus ??
                      (value.isNotEmpty && !managed
                          ? _t(
                              'Estás usando tu clave personal.',
                              'Direct connection with your credential.',
                            )
                          : _t(
                              'Al activar, Eri y TMDB reciben consultas de títulos, idioma e identificadores. No necesitas una cuenta de TMDB.',
                              'When enabled, Eri and TMDB receive title searches, language and identifiers. No TMDB account required.',
                            )),
            trailing: locked
                ? const Icon(Icons.lock_outline)
                : Text(value.isNotEmpty ? _t('Desactivar', 'Disable') :
                    _tmdbStatus == null ? _t('Usar Eri', 'Use Eri') : _t('Reintentar', 'Retry')),
            onTap: _checkingTmdb || locked ? null : _sharedTmdb,
          ),
          if (JiruHubStorage.credentialPending(SettingKey.tmdbKey))
            _keyringNotice(SettingKey.tmdbKey),
        ],
      ),
    );
  }

  Widget _personalTmdb() {
    final value = _setting(SettingKey.tmdbKey, '');
    final managed = value == TmdbCredential.managed;
    final locked = value.isEmpty && JiruHubStorage.credentialPending(SettingKey.tmdbKey);
    return SettingsSection(
      icon: Icons.key_rounded,
      title: 'TMDB',
      subTitle: _t(
        'Si ya usas la conexión de Eri, no necesitas configurar una clave.',
        'A personal key is optional when using Eri.',
      ),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (JiruHubStorage.credentialPending(SettingKey.tmdbKey))
            _keyringNotice(SettingKey.tmdbKey),
          SettingsIntpuTile(
            title: _t('Usar credencial personal', 'Use a personal credential'),
            validator: (s) =>
                s.trim().isEmpty ||
                    (s.trim() != TmdbCredential.managed && TmdbCredential.parse(s) != null)
                ? null
                : _t('Revisa la clave o el token de lectura.', 'Check the key or read token.'),
            buildSubtitle: () => 'settings.tmdb-key-subtitle'.i18n,
            obscureText: true,
            onChanged: _saveTmdbCredential,
            enabled: !_checkingTmdb && !locked,
            buildText: () => managed ? '' : value,
          ),
          if (value.isNotEmpty && !managed)
            SettingsTile(
              title: _t('Conexión con TMDB', 'TMDB connection'),
              buildSubtitle: () => _checkingTmdb
                  ? 'settings.checking'.i18n
                  : _tmdbStatus ??
                        _t('Comprueba la credencial guardada.', 'Verify the saved credential.'),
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
      ),
    );
  }

  Widget _credits() => SettingsSection(
    title: _t('Créditos de los servicios', 'Service credits'),
    icon: Icons.attribution_rounded,
    content: Column(
      children: [
        SettingsTile(
          title: _t('Créditos de TMDB', 'TMDB attribution'),
          buildSubtitle: () =>
              'This product uses the TMDB API but is not endorsed or certified by TMDB.',
          onTap: () => _openLink(Uri.parse('https://www.themoviedb.org')),
        ),
        SettingsTile(
          title: 'detail.music-attribution'.i18n,
          buildSubtitle: () => 'settings.anime-themes-attribution'.i18n,
          onTap: () => _openLink(Uri.parse('https://animethemes.moe')),
        ),
      ],
    ),
  );

  Widget _ratingsSection() => SettingsSection(
    icon: Icons.star_border_rounded,
    title: _t('Valoraciones de IMDb', 'IMDb ratings'),
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsTile(
          title: _t('Importar valoraciones IMDb autorizadas', 'Import authorized IMDb ratings'),
          buildSubtitle: () =>
              "${_t('Uso personal. Importa un JSON con correspondencias verificadas de AniList e IMDb.', 'Personal use. Import JSON with verified AniList and IMDb mappings.')} ${ImdbRatingProvider.attribution}",
          trailing: const Icon(Icons.file_open),
          onTap: _importRatings,
        ),
        if (_setting<Map<Object?, Object?>>(SettingKey.homeImdbRatings, const {}).isNotEmpty)
          SettingsTile(
            title: _t('Eliminar valoraciones IMDb locales', 'Remove local IMDb ratings'),
            buildSubtitle: () => _t(
              'Vuelve a utilizar exclusivamente valoraciones de AniList.',
              'Use AniList ratings exclusively again.',
            ),
            onTap: () async {
              if (!await _confirm(
                'common.delete'.i18n,
                _t(
                  'Solo se eliminan las valoraciones importadas.',
                  'Only imported ratings will be deleted.',
                ),
              )) {
                return;
              }
              await JiruHubStorage.setSetting(SettingKey.homeImdbRatings, <int, double>{});
              _notice('common.save-success'.i18n);
            },
          ),
      ],
    ),
  );

  Widget _homeSection() => SettingsSection(
    icon: Icons.home_outlined,
    title: _t('Pantalla de inicio', 'Home screen'),
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSwitchTile(
          title: _t('Rotación del carrusel', 'Rotate featured titles'),
          buildValue: () => _setting(SettingKey.homeRotation, true),
          onChanged: (v) => JiruHubStorage.setSetting(SettingKey.homeRotation, v),
        ),
        if (_setting(SettingKey.homeRotation, true))
          SettingsRadiosTile<int>(
            title: _t('Tiempo entre imágenes', 'Time between images'),
            itemNameValue: {
              for (final n in [8, 12, 20]) '$n s': n,
            },
            buildGroupValue: () => _setting(SettingKey.homeRotationSeconds, 12),
            applyValue: (v) => JiruHubStorage.setSetting(SettingKey.homeRotationSeconds, v),
          ),
        SettingsSwitchTile(
          title: _t('Animaciones', 'Animations'),
          buildValue: () => _setting(SettingKey.homeAnimations, true),
          onChanged: (v) => JiruHubStorage.setSetting(SettingKey.homeAnimations, v),
        ),
        SettingsRadiosTile<String>(
          title: _t('Rendimiento', 'Performance'),
          itemNameValue: {
            _t('Económico', 'Economy'): 'economy',
            _t('Equilibrado', 'Balanced'): 'balanced',
            _t('Cinematográfico', 'Cinematic'): 'cinematic',
          },
          buildGroupValue: () => HomePerformanceProfile.parse(
            JiruHubStorage.getSetting(SettingKey.homePerformanceProfile),
          ).name,
          applyValue: (v) => JiruHubStorage.setSetting(SettingKey.homePerformanceProfile, v),
        ),
        SettingsRadiosTile<int>(
          title: _t('Cantidad de recomendaciones', 'Number of recommendations'),
          itemNameValue: const {'3': 3, '6': 6, '8': 8},
          buildGroupValue: () => _setting(SettingKey.homeRecommendationCount, 6),
          applyValue: (v) => JiruHubStorage.setSetting(SettingKey.homeRecommendationCount, v),
        ),
      ],
    ),
  );

  Widget _previewSection(){
    const defaultAudio = HomeTrailerAudio();
    final audio = JiruHubStorage.trailerAudio;
    final prefs=HomeMediaPreferences(autoplay:JiruHubStorage.homeAutoplay,
      youtube:_setting(SettingKey.homeYouTubePreview,false),
      profile:HomePerformanceProfile.parse(JiruHubStorage.getSetting(SettingKey.homePerformanceProfile)),
      seconds:HomeMediaPreferences.parseSeconds(JiruHubStorage.getSetting(SettingKey.homePreviewSeconds)),
      fullPreview:_setting(SettingKey.homeFullPreview,false));
    return SettingsSection(icon:Icons.ondemand_video,title:_t('Avances de vídeo','Video previews'),
      content:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        if (VanguardGuard.shared.protected) _compatibilityNotice(),
        if (PreviewRecovery.shared.safeMode)
          Padding(padding: const EdgeInsets.all(12), child: Text(_t(
            'Modo seguro. YouTube integrado está pausado durante esta sesión. Cierra Sameeri normalmente y vuelve a abrirlo para recuperar tus ajustes.',
            'Safe mode. Embedded YouTube is paused for this session. Close Sameeri normally and reopen it to restore your settings.'))),
        SettingsSwitchTile(title:_t('Reproducción automática en Inicio','Autoplay on Home'),
          enabled:prefs.profile.autoplay,buildValue:()=>JiruHubStorage.homeAutoplay,
          buildSubtitle:()=>prefs.profile.autoplay?_t('Inicia los avances de YouTube al mostrar una recomendación. Si el navegador bloquea el sonido, el avance empieza silenciado.',
              'Start YouTube previews when a recommendation appears. If the browser blocks sound, previews start muted.'):
            _t('El perfil económico desactiva los reproductores integrados.','Economy mode disables embedded players.'),
          onChanged:(v)=>JiruHubStorage.setSetting(SettingKey.homeAutoplay,v)),
        if (!Platform.isAndroid) SettingsSwitchTile(
          title:_t('Reproducción automática en las fichas','Autoplay on anime details'),
          enabled:prefs.profile.autoplay,
          buildValue:()=>JiruHubStorage.detailAutoplay,
          buildSubtitle:()=>_t('Inicia el avance al abrir la ficha de un anime.',
            'Start the trailer when opening an anime detail page.'),
          onChanged:(v)=>JiruHubStorage.setSetting(SettingKey.detailAutoplay,v)),
        SettingsSwitchTile(
          title:_t('Sonido de los avances','Trailer sound'),
          buildValue:()=>JiruHubStorage.trailerAudio.soundEnabled,
          buildSubtitle:()=>Platform.isAndroid ? _t('Sonido inicial del carrusel de Inicio.', 'Initial sound on Home.') : _t('Se aplica a Inicio y a las fichas. Recordamos el volumen que elijas en el reproductor.',
            'Applies to Home and anime details. The player remembers your volume.'),
          onChanged:JiruHubStorage.setTrailerSound),
        SettingsSwitchTile(title:_t('Reproductor integrado de YouTube','Embedded YouTube player'),
          // Saved permission remains editable without lifting this session's
          // block. This lets a user opt out before leaving recovery mode.
          buildSubtitle:()=>PreviewRecovery.shared.safeMode
            ? _t('Este permiso se aplicará al volver a abrir Sameeri. Desactívalo para mantener los avances integrados apagados.',
              'This permission applies on the next normal start. Turn it off to keep embedded trailers disabled.')
            : homeEmbedAvailable?_t('Permitir conexiones con YouTube para avances integrados.','Allow YouTube connections for embedded previews.'):
            _t('El permiso se guarda, pero la integración nativa no está disponible en esta configuración.','Permission is saved, but native integration is unavailable in this configuration.'),
          buildValue:()=>_setting(SettingKey.homeYouTubePreview,false),
          onChanged:(v)=>JiruHubStorage.setSetting(SettingKey.homeYouTubePreview,v)),
        if(prefs.profile.autoplay)...[
        SettingsSwitchTile(title:_t('Reproducir el avance completo','Play full trailer'),
          enabled:prefs.profile.autoplay,
          buildValue:()=>_setting(SettingKey.homeFullPreview,false),
          onChanged:(v)=>JiruHubStorage.setSetting(SettingKey.homeFullPreview,v)),
        if(!prefs.fullPreview)
        SettingsRadiosTile<int>(title:_t('Duración máxima del avance','Maximum preview duration'),
          enabled:prefs.profile.autoplay && !prefs.fullPreview,
          itemNameValue:{_t('Según perfil','Profile default'):0,for(final n in [10,15,20,30])'$n s':n},
          buildGroupValue:()=>HomeMediaPreferences.parseSeconds(JiruHubStorage.getSetting(SettingKey.homePreviewSeconds)),
          applyValue:(v)=>JiruHubStorage.setSetting(SettingKey.homePreviewSeconds,v)),
        ],
        if (audio != defaultAudio)
          SettingsTile(
            title:_t('Restablecer sonido al 100 %','Reset sound to 100%'),
            onTap:()=>JiruHubStorage.setSetting(SettingKey.homeTrailerAudio,defaultAudio.toMap()),
          ),
      ]));
  }

  Widget _contentSection() => SettingsSection(
    icon: Icons.tune_rounded,
    title: _t('Contenido', 'Content'),
    content: Column(
      children: [
        SettingsSwitchTile(
          title: 'settings.anime-themes'.i18n,
          buildSubtitle: () => 'settings.anime-themes-description'.i18n,
          buildValue: () => AnimeThemesProvider.enabled,
          onChanged: AnimeThemesProvider.setEnabled,
        ),
        if (isStoreEdition)
          SettingsTile(
            title: _t('Condiciones del servicio', 'Terms of service'),
            buildSubtitle: () => _t('Uso de fuentes y denuncias de contenido', 'Source rules and content reports'),
            onTap: () => _openLink(Uri.parse(serviceTermsUrl)),
          ),
        if (!isStoreEdition) SettingsSwitchTile(
          title: 'settings.nsfw'.i18n,
          buildSubtitle: () => "settings.nsfw-subtitle".i18n,
          buildValue: () {
            return _setting(SettingKey.enableNSFW, false);
          },
          onChanged: (value) async {
            await JiruHubStorage.setSetting(SettingKey.enableNSFW, value);
            if (Get.isRegistered<ExtensionRepoPageController>()) {
              unawaited(Get.find<ExtensionRepoPageController>().onRefresh());
            }
          },
        ),
      ],
    ),
  );

  Widget _catalogPermissions() => SettingsSection(
    icon: Icons.privacy_tip_outlined,
    title: _t('Servicios en línea', 'Online services'),
    subTitle: _t('Elige qué consultas puede hacer Eri.', 'Choose what Eri can look up online.'),
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSwitchTile(
          title: 'search.unified-engine'.i18n,
          buildSubtitle: () =>
              "${'search.unified-engine-explanation'.i18n} ${_t('Los avances se consultan en AniList y Jikan. Para las miniaturas se envían los identificadores del anime a Kitsu y Ani.zip.', 'Trailers use AniList and Jikan. Episode thumbnails use the anime identifiers on Kitsu and Ani.zip.')}",
          buildValue: () => AnimeDiscovery.metadataEnabled,
          onChanged: (value) async {
            await AnimeDiscovery.setMetadataEnabled(value);
            if (!value) HeroTmdbArtwork.clear();
          },
        ),
        SettingsSwitchTile(
          title: 'search.metadata-opt-in'.i18n,
          buildSubtitle: () => 'search.metadata-explanation'.i18n,
          buildValue: () => AnimeDiscovery.discoverMetadataEnabled,
          onChanged: (v) => JiruHubStorage.setSetting(SettingKey.discoverOnlineMetadata, v),
        ),
        SettingsSwitchTile(
          title: _t('Imágenes de TMDB', 'TMDB images'),
          buildSubtitle: () => _t(
            'Usa la conexión de TMDB de Cuentas vinculadas. Las sinopsis en español también requieren el permiso de catálogo.',
            'Uses TMDB from Linked accounts. Spanish descriptions also require catalog permission.',
          ),
          buildValue: () => HeroTmdbArtwork.enabled,
          onChanged: (value) async {
            await JiruHubStorage.setSetting(SettingKey.homeTmdbArtwork, value);
            HeroTmdbArtwork.clear();
          },
        ),
      ],
    ),
  );

  Widget _recommendationsSection() => SettingsSection(
    icon: Icons.auto_awesome_outlined,
    title: _t('Recomendaciones', 'Recommendations'),
    content: Column(
      children: [
        SettingsSwitchTile(
          title: _t('Catálogo y recomendaciones en línea', 'Online catalog and recommendations'),
          buildSubtitle: () => _t(
            'Muestra estrenos, tendencias y sugerencias para hasta 5 títulos. AniList puede recibir hasta 20 títulos del historial y la biblioteca, sus identificadores conocidos y hasta 3 géneros o etiquetas. Las notas, el progreso y los clics se quedan en tu dispositivo. Al desactivar, Para ti usa el catálogo local y borra los datos adicionales de reproducción.',
            'Shows releases and trends, and looks up recommendations for up to five representative titles. AniList may receive up to twenty titles from history and library for identification, known media IDs, and up to three genres or tags derived from your interests. Ratings, progress and click counters stay on-device. Turning it off uses only local recommendations and removes additional playback activity data.',
          ),
          buildValue: () => AnimeDiscovery.enabled,
          onChanged: (value) async {
            await AnimeDiscovery.setEnabled(value);
            if (!value) {
              HeroTmdbArtwork.clear();
              RecommendationDiagnostics.clear();
            }
          },
        ),
        SettingsTile(
          title: _t(
            'Restablecer preferencias de recomendaciones',
            'Reset recommendation preferences',
          ),
          buildSubtitle: () => _t(
            'Elimina votos, títulos ocultos y datos adicionales de actividad. Conserva tu biblioteca y tu historial.',
            'Removes votes, hidden titles and additional activity data. Your library and history are kept.',
          ),
          onTap: () async {
            if (!await _confirm(
              _t('Restablecer recomendaciones', 'Reset recommendations'),
              _t(
                'Se eliminarán tus preferencias aprendidas.',
                'Your learned preferences will be deleted.',
              ),
            )) {
              return;
            }
            await Future.wait<void>([
              PlaybackTasteStore.clear(),
              RecommendationInteractionStore.clear(),
              RecommendationPresentationCache.clear(),
              if (JiruHubStorage.homeActivity != null)
                JiruHubStorage.homeActivity!.clearMap(HomeActivityStore.feedbackKey),
            ]);
            RecommendationDiagnostics.clear();
            _notice('common.save-success'.i18n);
          },
        ),
      ],
    ),
  );

  Widget _downloadSection() => DownloadStorageSummary(
    manager: episodeDownloads,
    es: _spanish,
    manage: () {
      if (Platform.isAndroid) {
        Get.find<MainController>().changeTab(4);
      } else {
        router.go('/downloads');
      }
    },
    openFolder: Platform.isAndroid ? null : (folder) => _openLink(Uri.directory(folder)),
  );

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

  Widget _debugSection() => SettingsSection(
    icon: Icons.bug_report_outlined,
    title: _t('Extensiones', 'Extensions'),
    subTitle: 'settings.extension-log-subtitle'.i18n,
    content: Obx(() {
      final open = c.extensionLogWindowId.value != -1;
      return SettingsSwitchTile(
        title: 'settings.extension-log'.i18n,
        buildValue: () => open,
        onChanged: c.toggleExtensionLogWindow,
      );
    }),
  );
  Widget _updateSection() => SettingsSection(
    icon: Icons.system_update_outlined,
    title: _t('Actualizaciones', 'Updates'),
    subTitle: _t(
      'Versión instalada ${packageInfo.version}',
      'Installed version ${packageInfo.version}',
    ),
    content: WindowsUpdater.packaged
        ? SettingsTile(
            title: _t(
              'Microsoft Store administra las actualizaciones de Eri.',
              'Microsoft Store manages updates for Eri.',
            ),
          )
        : VanguardGuard.shared.protected
        ? _compatibilityNotice()
        : Column(
            children: [
              SettingsSwitchTile(
                title: 'settings.auto-check-update'.i18n,
                buildSubtitle: () => 'settings.auto-check-update-subtitle'.i18n,
                buildValue: () => _setting(SettingKey.autoCheckUpdate, true),
                onChanged: (value) => JiruHubStorage.setSetting(SettingKey.autoCheckUpdate, value),
              ),
              if (Platform.isAndroid && !isTvEdition && _setting(SettingKey.autoCheckUpdate, true))
                SettingsSwitchTile(
                  title: _t('Descarga automática', 'Automatic download'),
                  buildSubtitle: () => _t(
                    'Descargar al iniciar Eri en redes sin límite de datos. Android pedirá confirmar la instalación.',
                    'Download on startup on unmetered networks. Android will ask before installing.'),
                  buildValue: () => _setting(SettingKey.androidAutoDownload, false),
                  onChanged: (value) => JiruHubStorage.setSetting(SettingKey.androidAutoDownload, value),
                ),
              SettingsTile(
                title: _t('Buscar una versión nueva', 'Check for a new version'),
                trailing: PlatformFilledButton(
                  onPressed: _checkingUpdate ? null : _checkUpdate,
                  child: Text(_checkingUpdate ? 'settings.checking'.i18n : 'settings.check'.i18n),
                ),
              ),
            ],
          ),
  );

  @override
  Widget build(BuildContext context) {
    final content = StreamBuilder<BoxEvent>(
      stream: _changes,
      builder: (context, _) => SettingsCategoryLayout(
        initialCategory: widget.account ? 'account' : widget.profiles ? 'profiles' : null,
        title: 'common.settings'.i18n,
        searchHint: _t('Buscar en ajustes', 'Search settings'),
        noResults: _t(
          'No se encontraron ajustes. Prueba con otra palabra.',
          'No matching settings. Try another word.',
        ),
        categories: _categories(),
      ),
    );
    if (Platform.isAndroid) return Scaffold(
      appBar: widget.account || widget.profiles ? AppBar(
        toolbarHeight: 48,
        title: Text(widget.account ? _t('Cuentas vinculadas', 'Linked accounts') : _t('Perfiles', 'Profiles')),
      ) : null,
      body: SafeArea(child: content),
    );
    if (!Get.isRegistered<PaletteController>()) return content;
    final palette = Get.find<PaletteController>();
    final base = Theme.of(context);
    final desktop = fluent.FluentTheme.of(context);
    return Obx(() {
      final theme = palette.chrome.materialTheme(base);
      return Theme(
        data: theme,
        child: fluent.FluentTheme(
          data: desktop.copyWith(
            accentColor: fluent.ColorExtension(theme.colorScheme.primary).toAccentColor(),
          ),
          child: content,
        ),
      );
    });
  }
}
