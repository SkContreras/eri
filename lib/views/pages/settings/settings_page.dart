import 'dart:io';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:jiruhub/models/home_media_preferences.dart';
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
import 'package:jiruhub/views/widgets/settings/settings_expander_tile.dart';
import 'package:jiruhub/views/widgets/settings/settings_input_tile.dart';
import 'package:jiruhub/views/widgets/settings/settings_radios_tile.dart';
import 'package:jiruhub/views/widgets/settings/settings_switch_tile.dart';
import 'package:jiruhub/views/widgets/settings/settings_numberbox_button.dart';
import 'package:jiruhub/views/widgets/settings/settings_tile.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/data/services/home_activity_store.dart';
import 'package:jiruhub/data/services/playback_taste_store.dart';
import 'package:jiruhub/utils/application.dart';
import 'package:jiruhub/views/widgets/list_title.dart';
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
  bool _checkingTmdb = false;
  String? _tmdbStatus;

  @override
  void initState() {
    c = Get.put(SettingsController());
    super.initState();
  }

  Future<void> _saveTmdbCredential(String input) async {
    final value = input.trim();
    if (value == JiruHubStorage.getSetting(SettingKey.tmdbKey)) return;
    setState(() => _tmdbStatus = null);
    HeroTmdbArtwork.clear();
    try {
      await JiruHubStorage.setSetting(SettingKey.tmdbKey, value);
    } catch (_) {
      if (mounted) {
        setState(() => _tmdbStatus = 'No se pudo guardar la credencial.');
      }
    }
  }

  Future<void> _checkTmdbCredential() async {
    if (_checkingTmdb) return;
    final value = JiruHubStorage.getSetting(SettingKey.tmdbKey);
    setState(() {
      _checkingTmdb = true;
      _tmdbStatus = null;
    });
    final result = await TmdbApi.checkCredential(value);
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
    final es=Localizations.localeOf(context).languageCode=='es';
    final pref=UnifiedCatalogStore.preference(null);
    final sources=<String,String>{
      for(final e in ExtensionUtils.runtimes.entries)
        if(e.value.extension.type==ExtensionType.bangumi&&SearchSourceAccess.canOpen(e.key))
          e.key:e.value.extension.name,
    };
    final chosen=pref.package!=null&&sources.containsKey(pref.package)?pref.package:null;
    final sourceChoices=<String,String>{es?'Sin fuente preferida':'No preferred source':'',for(final e in sources.entries)'${e.value} (${e.key})':e.key};
    Future<void> save(SourcePreference value)async{
      await UnifiedCatalogStore.savePreference(null,value);
      if(mounted)setState((){});
    }
    return SettingsExpanderTile(icon:Icons.high_quality_outlined,
      title:es?'Evaluación y selección de fuentes':'Source evaluation and selection',
      subTitle:es?'Calidad, estabilidad, consumo y preferencias globales':'Quality, stability, data and global preferences',
      content:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        SettingsRadiosTile<SourceMode>(title:es?'Modo predeterminado':'Default mode',
          itemNameValue:{for(final m in SourceMode.values)'detail.catalog-mode-${m.name}'.i18n:m},
          buildGroupValue:()=>pref.mode,applyValue:(mode){
            if(mode==SourceMode.manual&&chosen==null&&sources.isEmpty)return;
            save(SourcePreference(mode:mode,package:chosen??(mode==SourceMode.manual||mode==SourceMode.favorite?sources.keys.firstOrNull:null),
              audio:pref.audio,edition:pref.edition,recover:pref.recover));
          }),
        SettingsRadiosTile<String>(title:es?'Fuente favorita':'Preferred source',itemNameValue:sourceChoices,
          buildGroupValue:()=>chosen??'',applyValue:(value){
            save(SourcePreference(mode:value.isEmpty&&pref.mode==SourceMode.manual?SourceMode.auto:pref.mode,
              package:value.isEmpty?null:value,audio:pref.audio,edition:pref.edition,recover:pref.recover));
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
            if(mounted)setState((){});
          }),
        SettingsTile(title:es?'Restablecer mediciones de calidad':'Reset quality measurements',
          buildSubtitle:()=>es?'Solo elimina estadísticas de fuentes; conserva biblioteca, preferencias e historial de episodios.':
            'Removes source statistics only; keeps library, preferences and episode history.',
          onTap:()async{await UnifiedCatalogStore.clearQuality();if(mounted)setState((){});}),
      ]),
    );
  }

  Widget _episodeCrosswalkSettings(){
    final es=Localizations.localeOf(context).languageCode=='es';
    return SettingsExpanderTile(icon:Icons.compare_arrows,
      title:es?'Equivalencias de episodios':'Episode crosswalks',
      subTitle:'Anime-Lists · AniDB / TMDB',
      content:FutureBuilder<void>(future:AnimeListsStore.initialize(),builder:(context,_)=>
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
            SettingsTile(title:'Anime-Lists',buildSubtitle:()=>es?'Fuente original; verifica los derechos de uso.':'Original source; verify your usage rights.',
              onTap:()=>ExternalBrowserService.open(Uri.parse(AnimeListsMapping.repository))),
            if(state.digest!=null)SettingsTile(title:es?'Eliminar equivalencias importadas':'Remove imported mappings',
              onTap:state.busy?null:()async{await AnimeListsStore.remove();}),
          ]);
        })),
    );
  }

  Widget _offlineIdentitySettings(){
    final es=Localizations.localeOf(context).languageCode=='es';
    return SettingsExpanderTile(icon:Icons.storage_outlined,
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
              onTap:()=>ExternalBrowserService.open(Uri.parse(OfflineAnimeIndex.repository))),
            if(ready)SettingsTile(title:es?'Eliminar índice local':'Remove local index',
              buildSubtitle:()=>es?'No elimina favoritos ni historial.':'Does not remove favorites or history.',
              onTap:state.updating?null:()async{await OfflineAnimeDatabase.remove();if(mounted)setState((){});}),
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

  List<Widget> _buildContent() {
    return [
      if (!Platform.isAndroid) ...[
        Text(
          'common.settings'.i18n,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 16),
      ],
      _offlineIdentitySettings(),
      _episodeCrosswalkSettings(),
      _sourceQualitySettings(),
      if (!Platform.isAndroid) ...[
        SettingsExpanderTile(
          icon: Icons.home_outlined,
          title: 'Página de inicio',
          subTitle: 'Recomendaciones, privacidad y experiencia multimedia',
          open: true,
          content: Column(children: [
        SettingsSwitchTile(
          title: 'Imágenes y metadatos del destacado',
          buildSubtitle: () => 'Autoriza consultar el título destacado en AniList y su ID de tráiler en Jikan, sin analizar toda tu biblioteca.',
          buildValue: () => AnimeDiscovery.metadataEnabled,
          onChanged: (value) async {
            await AnimeDiscovery.setMetadataEnabled(value);
            if (!value) HeroTmdbArtwork.clear();
            if (mounted) setState(() {});
          },
        ),
        const SizedBox(height: 10),
        ValueListenableBuilder(
          valueListenable: JiruHubStorage.settings.listenable(keys: [
            SettingKey.homeAutoplay, SettingKey.homeYouTubePreview,
            SettingKey.homePerformanceProfile, SettingKey.homePreviewSeconds,
          ]),
          builder: (context, box, _) {
            final prefs = HomeMediaPreferences(
              autoplay: box.get(SettingKey.homeAutoplay) == true,
              youtube: box.get(SettingKey.homeYouTubePreview) == true,
              profile: HomePerformanceProfile.parse(box.get(SettingKey.homePerformanceProfile)),
              seconds: HomeMediaPreferences.parseSeconds(box.get(SettingKey.homePreviewSeconds)),
            );
            return SettingsExpanderTile(
              icon: Icons.ondemand_video, title: 'Reproducción de avances',
              subTitle: 'Preferencias de reproducción y privacidad', open: true,
              content: Column(children: [
                SettingsSwitchTile(title: 'Reproducción automática',
                  buildSubtitle: () => 'Mostrar avances al explorar el inicio.',
                  buildValue: () => prefs.autoplay,
                  onChanged: (v) => JiruHubStorage.setSetting(SettingKey.homeAutoplay, v)),
                SettingsSwitchTile(title: 'Reproductor integrado de YouTube',
                  buildSubtitle: () => embeddedYouTubeAvailable
                    ? 'Permitir conexiones con YouTube para avances integrados.'
                    : 'Guardar permiso; integración aún pendiente de validación nativa.',
                  buildValue: () => prefs.youtube,
                  onChanged: (v) => JiruHubStorage.setSetting(SettingKey.homeYouTubePreview, v)),
                SettingsRadiosTile<String>(title: 'Perfil de rendimiento (Inicio y Descubrir)',
                  itemNameValue: const {'Económico':'economy','Equilibrado':'balanced','Cinematográfico':'cinematic'},
                  buildGroupValue: () => prefs.profile.name,
                  applyValue: (v) => JiruHubStorage.setSetting(SettingKey.homePerformanceProfile, v)),
                SettingsRadiosTile<int>(title: 'Duración máxima del avance',
                  itemNameValue: const {'Según perfil':0,'10 segundos':10,'15 segundos':15,'20 segundos':20,'30 segundos':30},
                  buildGroupValue: () => prefs.seconds,
                  applyValue: (v) => JiruHubStorage.setSetting(SettingKey.homePreviewSeconds, v)),
                Padding(padding: const EdgeInsets.all(12), child: Text(
                  !prefs.profile.autoplay ? 'Perfil económico: sin reproductores integrados.'
                  : '${prefs.automatic ? "Autoplay activo" : "Solo reproducción manual"} · Hasta ${prefs.limit.inSeconds} s · '
                    '${prefs.youtube && embeddedYouTubeAvailable ? "YouTube permitido" : prefs.youtube ? "YouTube pendiente de validación" : "YouTube integrado desactivado"} · '
                    'Inicio silenciado')),
              ]),
            );
          },
        ),
        const SizedBox(height: 10),
        SettingsSwitchTile(
          title: 'Catálogo y recomendaciones en línea',
          buildSubtitle: () => 'Muestra estrenos y tendencias, y consulta recomendaciones de la comunidad para hasta cinco títulos representativos. AniList puede recibir hasta ocho nombres del historial y favoritos para identificarlos. Las notas y el progreso permanecen en el dispositivo. Si desactivas el permiso, Para ti solo usa el catálogo local y se eliminan los datos adicionales de reproducción.',
          buildValue: () => AnimeDiscovery.enabled,
          onChanged: (value) async {
            await AnimeDiscovery.setEnabled(value);
            if (!value) HeroTmdbArtwork.clear();
            if (mounted) setState(() {});
          },
        ),
        const SizedBox(height: 10),

            SettingsSwitchTile(
              title: 'Imágenes de TMDB',
              buildSubtitle: () => 'Carga imágenes y logotipos del destacado con tu credencial de TMDB. La sinopsis en español usa esa credencial y el permiso de catálogo correspondiente.',
              buildValue: () => HeroTmdbArtwork.enabled,
              onChanged: (value) async {
                await JiruHubStorage.setSetting(SettingKey.homeTmdbArtwork, value);
                HeroTmdbArtwork.clear();
                if (mounted) setState(() {});
              },
            ),
            SettingsTile(
              title: 'Créditos de TMDB',
              buildSubtitle: () => 'This product uses the TMDB API but is not endorsed or certified by TMDB.',
              onTap: () => ExternalBrowserService.open(Uri.parse('https://www.themoviedb.org')),
            ),
            SettingsSwitchTile(
              title: 'Rotación automática',
              buildValue: () => JiruHubStorage.getSetting(SettingKey.homeRotation) == true,
              onChanged: (value) async {
                await JiruHubStorage.setSetting(SettingKey.homeRotation, value);
                if (mounted) setState(() {});
              },
            ),
            SettingsSwitchTile(
              title: 'Animaciones cinematográficas (Inicio y Descubrir)',
              buildValue: () => JiruHubStorage.getSetting(SettingKey.homeAnimations) == true,
              onChanged: (value) async {
                await JiruHubStorage.setSetting(SettingKey.homeAnimations, value);
                if (mounted) setState(() {});
              },
            ),
            SettingsRadiosTile<int>(
              title: 'Cantidad de recomendaciones',
              itemNameValue: const {'3':3,'6':6,'8':8},
              buildGroupValue: () => [3,6,8].contains(JiruHubStorage.getSetting(SettingKey.homeRecommendationCount))
                ? JiruHubStorage.getSetting(SettingKey.homeRecommendationCount) as int : 6,
              applyValue: (value) => JiruHubStorage.setSetting(SettingKey.homeRecommendationCount, value),
            ),
            SettingsTile(
              title: 'Importar valoraciones IMDb autorizadas',
              buildSubtitle: () => 'Uso personal. Importa un JSON con correspondencias verificadas de AniList e IMDb. ${ImdbRatingProvider.attribution}',
              trailing: const Icon(Icons.file_open),
              onTap: () async {
                try {
                  final selected = await FilePicker.platform.pickFiles(
                    type: FileType.custom, allowedExtensions: ['json']);
                  final path = selected?.files.single.path;
                  if (path == null) return;
                  final file = File(path);
                  if (await file.length() > 2 * 1024 * 1024) throw const FormatException('Archivo demasiado grande');
                  final ratings = ImdbRatingProvider.parse(await file.readAsString());
                  await JiruHubStorage.setSetting(SettingKey.homeImdbRatings, ratings);
                  if (!mounted) return;
                  setState(() {});
                  await fluent.showDialog(context: context, builder: (context) => fluent.ContentDialog(
                    title: const Text('IMDb'),
                    content: Text('${ratings.length} valoraciones importadas.'),
                    actions: [fluent.Button(child: const Text('Aceptar'), onPressed: () => Navigator.pop(context))]));
                } catch (_) {
                  if (!mounted) return;
                  await fluent.showDialog(context: context, builder: (context) => fluent.ContentDialog(
                    title: const Text('IMDb'),
                    content: const Text('No se pudo importar el archivo. Revisa el formato y las correspondencias.'),
                    actions: [fluent.Button(child: const Text('Aceptar'), onPressed: () => Navigator.pop(context))]));
                }
              },
            ),
            SettingsTile(
              title: 'Eliminar valoraciones IMDb locales',
              buildSubtitle: () => 'Vuelve a utilizar exclusivamente valoraciones de AniList.',
              trailing: const Icon(Icons.delete_outline),
              onTap: () async {
                await JiruHubStorage.setSetting(SettingKey.homeImdbRatings, <int, double>{});
                if (mounted) setState(() {});
              },
            ),
            SettingsTile(
              title: 'Restablecer preferencias de recomendaciones',
              buildSubtitle: () => 'Elimina los votos, títulos ocultos y datos adicionales de actividad; no modifica biblioteca ni historial.',
              trailing: const Icon(Icons.refresh),
              onTap: () async {
                await Future.wait<void>([
                  PlaybackTasteStore.clear(),
                  if (JiruHubStorage.homeActivity != null)
                    JiruHubStorage.homeActivity!.clearMap(HomeActivityStore.feedbackKey),
                ]);
                if (mounted) setState(() {});
              },
            ),
            SettingsRadiosTile<int>(
              title: 'Tiempo entre imágenes',
              itemNameValue: const {'8 segundos':8,'12 segundos':12,'20 segundos':20},
              buildGroupValue: () => [8,12,20].contains(JiruHubStorage.getSetting(SettingKey.homeRotationSeconds))
                ? JiruHubStorage.getSetting(SettingKey.homeRotationSeconds) as int : 12,
              applyValue: (value) => JiruHubStorage.setSetting(SettingKey.homeRotationSeconds, value),
            ),
          ]),
        ),
        const SizedBox(height: 10),
      ],
      // 常规设置
      SettingsExpanderTile(
        icon: fluent.FluentIcons.developer_tools,
        androidIcon: Icons.construction,
        title: 'settings.general'.i18n,
        subTitle: 'settings.general-subtitle'.i18n,
        content: Column(
          children: [
            SettingsIntpuTile(
              title: 'Credencial de TMDB',
              buildSubtitle: () => 'Opcional. Admite una clave API v3 o un token de lectura v4.',
              obscureText: true,
              onChanged: _saveTmdbCredential,
              buildText: () =>
                  JiruHubStorage.getSetting(SettingKey.tmdbKey) as String? ?? '',
            ),
            SettingsTile(
              title: 'Conexión con TMDB',
              buildSubtitle: () => _checkingTmdb
                  ? 'Comprobando…'
                  : _tmdbStatus ?? 'Comprueba la credencial guardada.',
              trailing: Platform.isAndroid
                  ? TextButton(
                      onPressed: _checkingTmdb ? null : _checkTmdbCredential,
                      child: const Text('Comprobar'),
                    )
                  : fluent.Button(
                      onPressed: _checkingTmdb ? null : _checkTmdbCredential,
                      child: const Text('Comprobar'),
                    ),
            ),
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
              applyValue: (value) {
                JiruHubStorage.setSetting(SettingKey.language, value);
                I18nUtils.changeLanguage(value);
              },
              buildGroupValue: () {
                return _setting(SettingKey.language,'en');
              },
            ),
            // 主题设置
            SettingsRadiosTile<String>(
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
              applyValue: (value) {
                Get.find<ApplicationController>().changeTheme(value);
              },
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
              onChanged: (value) {
                JiruHubStorage.setSetting(SettingKey.autoCheckUpdate, value);
              },
            ),
            // NSFW
            SettingsSwitchTile(
              title: 'settings.nsfw'.i18n,
              buildSubtitle: () => "settings.nsfw-subtitle".i18n,
              buildValue: () {
                return _setting(SettingKey.enableNSFW,false);
              },
              onChanged: (value) {
                JiruHubStorage.setSetting(SettingKey.enableNSFW, value);
              },
            ),
          ],
        ),
      ),
      const SizedBox(height: 10),
      // 扩展仓库
      SettingsExpanderTile(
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
                return _setting(SettingKey.jiruhubRepoUrl,'https://raw.githubusercontent.com/jephersonRD/JiruHub/main');
              },
              onChanged: (value) {
                JiruHubStorage.setSetting(SettingKey.jiruhubRepoUrl, value);
                Get.find<ExtensionRepoPageController>().onRefresh();
              },
              buildText: () {
                return _setting(SettingKey.jiruhubRepoUrl,'https://raw.githubusercontent.com/jephersonRD/JiruHub/main');
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
      const SizedBox(height: 10),
      // 视频播放器
      SettingsExpanderTile(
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
                    showDialog(
                      context: context,
                      builder: (context) => const BTDialog(),
                    );
                  },
                  child: Text('settings.bt-server-manager'.i18n),
                ),
                desktopWidget: fluent.FilledButton(
                  onPressed: () {
                    fluent.showDialog(
                      context: context,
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
              applyValue: (value) {
                JiruHubStorage.setSetting(SettingKey.videoPlayer, value);
              },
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
                  'settings.episode-render-auto'.i18n: EpisodeRenderMode.auto.name,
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
            if (!Platform.isAndroid) ...[
              Text("settings.skip-interval".i18n),
              const SizedBox(height: 2),
              Text(
                "settings.skip-interval-subtitle".i18n,
                style: const TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 15),
              Column(
                children: [
                  Row(children: [
                    Expanded(
                        child: SettingNumboxButton(
                      title: "key I",
                      button1text: "1s",
                      button2text: "0.1s",
                      onChanged: (value) {
                        JiruHubStorage.setSetting(
                            SettingKey.keyI, value ?? 10.0);
                      },
                      numberBoxvalue:
                          _numberSetting(SettingKey.keyI,10.0),
                    )),
                    const SizedBox(width: 30),
                    Expanded(
                        child: SettingNumboxButton(
                      title: "key J",
                      button1text: "1s",
                      button2text: "0.1s",
                      onChanged: (value) {
                        JiruHubStorage.setSetting(SettingKey.keyJ, value ?? -10.0);
                      },
                      numberBoxvalue:
                          _numberSetting(SettingKey.keyJ,-10.0),
                    ))
                  ]),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                          child: SettingNumboxButton(
                        title: "arrow left",
                        icon: const Icon(fluent.FluentIcons.chevron_left_med),
                        button1text: "1s",
                        button2text: "0.1s",
                        numberBoxvalue:
                            _numberSetting(SettingKey.arrowLeft,-2.0),
                        onChanged: (value) {
                          JiruHubStorage.setSetting(
                              SettingKey.arrowLeft, value ??= -2.0);
                        },
                      )),
                      const SizedBox(width: 30),
                      Expanded(
                          child: SettingNumboxButton(
                        title: "arrow right",
                        icon: const Icon(fluent.FluentIcons.chevron_right_med),
                        button1text: "1s",
                        button2text: "0.1s",
                        onChanged: (value) {
                          JiruHubStorage.setSetting(
                              SettingKey.arrowRight, value ??= 2);
                        },
                        numberBoxvalue:
                            _numberSetting(SettingKey.arrowRight,2.0),
                      ))
                    ],
                  )
                ],
              ),
            ]
          ],
        ),
      ),
      const SizedBox(height: 10),
      // 漫画阅读器设置
      SettingsExpanderTile(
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
              buildSubtitle: () =>
                  '${JiruHubStorage.getSetting(SettingKey.readingMode)}'.i18n,
              applyValue: (value) {
                JiruHubStorage.setSetting(SettingKey.readingMode, value);
              },
              buildGroupValue: () {
                return _setting(SettingKey.readingMode,'standard');
              },
            ),
          ],
        ),
      ),
      const SizedBox(height: 10),
      // 同步数据
      SettingsExpanderTile(
        icon: fluent.FluentIcons.sync,
        androidIcon: Icons.sync,
        content: Column(
          children: [
            SettingsSwitchTile(
              title: 'settings.auto-tracking'.i18n,
              buildSubtitle: () => 'settings.auto-tracking-subtitle'.i18n,
              buildValue: () {
                return _setting(SettingKey.autoTracking,true);
              },
              onChanged: (value) {
                JiruHubStorage.setSetting(SettingKey.autoTracking, value);
              },
            ),
            const SizedBox(height: 10),
            SettingsTile(
              isCard: true,
              icon: Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  image: const DecorationImage(
                    image: AssetImage('assets/icon/anilist.jpg'),
                  ),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              title: 'Anilist',
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                if (!Platform.isAndroid) {
                  router.push('/settings/anilist');
                } else {
                  Get.to(() => const AniListTrackingPage());
                }
              },
            ),
          ],
        ),
        title: 'settings.tracking'.i18n,
        subTitle: 'settings.tracking-subtitle'.i18n,
      ),
      const SizedBox(height: 20),
      // 高级
      ListTitle(title: 'settings.advanced'.i18n),
      const SizedBox(height: 20),
      // 网络设置
      SettingsExpanderTile(
        content: Column(
          children: [
            // UA
            SettingsIntpuTile(
              title: 'settings.network-ua'.i18n,
              buildSubtitle: () {
                if (!Platform.isAndroid) {
                  return 'settings.network-ua-subtitle'.i18n;
                }
                return _userAgent();
              },
              onChanged: (value) {
                JiruHubStorage.setUASetting(value);
              },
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
              buildSubtitle: () => 'settings.proxy-type-subtitle'.i18n,
              applyValue: (value) {
                JiruHubStorage.setSetting(SettingKey.proxyType, value);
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
              onChanged: (value) {
                JiruHubStorage.setSetting(SettingKey.proxy, value);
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
      ),
      const SizedBox(height: 10),
      // Debug
      SettingsExpanderTile(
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
              onChanged: (value) {
                JiruHubStorage.setSetting(SettingKey.saveLog, value);
              },
            ),
            const SizedBox(height: 10),
            // 导出日志
            SettingsTile(
              title: 'settings.export-log'.i18n,
              buildSubtitle: () => 'settings.export-log-subtitle'.i18n,
              trailing: PlatformWidget(
                androidWidget: TextButton(
                  onPressed: () async {
                    await MiruLog.flush();
                    await Share.shareXFiles([XFile(MiruLog.logFilePath)]);
                  },
                  child: Text('common.export'.i18n),
                ),
                desktopWidget: fluent.FilledButton(
                  onPressed: () async {
                    final path = await FilePicker.platform.saveFile(
                      type: FileType.custom,
                      allowedExtensions: ['log'],
                      fileName: 'jiruhub.log',
                    );
                    if (path != null) {
                      await MiruLog.flush();
                      await File(MiruLog.logFilePath).copy(path);
                    }
                  },
                  child: Text('common.export'.i18n),
                ),
              ),
            ),
          ],
        ),
      ),
      if (!Platform.isAndroid) ...[
        const SizedBox(height: 10),
        Obx(
          () {
            final value = c.extensionLogWindowId.value != -1;
            return SettingsSwitchTile(
              icon: const Icon(
                fluent.FluentIcons.bug,
                size: 24,
              ),
              title: 'settings.extension-log'.i18n,
              buildSubtitle: () => 'settings.extension-log-subtitle'.i18n,
              buildValue: () => value,
              onChanged: (value) {
                c.toggleExtensionLogWindow(value);
              },
              isCard: true,
            );
          },
        )
      ],
      // 关于
      const SizedBox(height: 20),
      ListTitle(title: 'settings.about'.i18n),
      const SizedBox(height: 20),
      SettingsTile(
        isCard: true,
        icon: const PlatformWidget(
          androidWidget: Icon(Icons.update),
          desktopWidget: Icon(fluent.FluentIcons.update_restore, size: 24),
        ),
        title: 'settings.upgrade'.i18n,
        buildSubtitle: () => FlutterI18n.translate(
          context,
          'settings.upgrade-subtitle',
          translationParams: {
            'version': packageInfo.version,
          },
        ),
        trailing: PlatformWidget(
          androidWidget: TextButton(
            onPressed: () {
              ApplicationUtils.checkUpdate(
                context,
                showSnackbar: true,
              );
            },
            child: Text('settings.upgrade-training'.i18n),
          ),
          desktopWidget: fluent.FilledButton(
            onPressed: () {
              ApplicationUtils.checkUpdate(
                context,
                showSnackbar: true,
              );
            },
            child: Text('settings.upgrade-training'.i18n),
          ),
        ),
      ),
      const SizedBox(height: 10),
      SettingsExpanderTile(
        leading: Image(
          image: AssetImage(Platform.isLinux || Platform.isWindows
              ? 'assets/icon/sameeri.png'
              : 'assets/icon/logo.png'),
          width: 24,
          height: 24,
        ),
        title: "サメeri",
        subTitle: "AGPL-3.0 License",
        open: true,
        noPage: true,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SelectableText(
              "サメeri es una aplicación de código abierto para ver videos y leer cómics y novelas mediante extensiones.",
            ),
            const SizedBox(height: 20),
            Text(
              'settings.links'.i18n,
            ),
            const SizedBox(height: 8),
            Wrap(
              children: [
                for (final link in c.links.entries)
                  fluent.Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: GestureDetector(
                        onTap: () async {
                          await ExternalBrowserService.open(
                            Uri.parse(link.value),
                          );
                        },
                        child: Text(
                          link.key,
                          style: const TextStyle(
                            color: Colors.blue,
                          ),
                        ),
                      ),
                    ),
                  )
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
                for (final contributor in c.contributors.entries)
                  MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      onTap: () => ExternalBrowserService.open(
                        Uri.parse(contributor.value),
                      ),
                      child: Text(
                        contributor.key,
                        style: const TextStyle(color: Colors.blue),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      )
    ];
  }

  Widget _buildAndroid(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('common.settings'.i18n),
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 10),
        children: _buildContent(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PlatformBuildWidget(
      androidBuilder: _buildAndroid,
      desktopBuilder: (context) => ListView(
        padding: const EdgeInsets.symmetric(horizontal: 30, vertical: 20),
        children: _buildContent(),
      ),
    );
  }
}
