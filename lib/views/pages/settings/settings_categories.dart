part of 'settings_page.dart';

/// Only descriptions and search terms are read until the user opens a section.
/// Keep the builders lazy, especially for downloads and local catalog data.
extension _SettingsNavigation on _SettingsPageState {
  List<SettingsCategory> _categories() {
    final preferences = _t('Preferencias', 'Preferences');
    final personal = _t('Tu espacio', 'Personal');
    final application = _t('Aplicación', 'Application');
    final discord = DiscordPlayback.supported;
    final patternKeywords = Platform.isAndroid ? ''
        : 'patrón patrones cristal vidrio banner prisma ondas órbitas liso background glass pattern waves orbits plain';
    return [
      SettingsCategory(
        'general',
        'settings.general'.i18n,
        Icons.tune_rounded,
        () => [_generalSection(), if (!Platform.isAndroid) _homeSection()],
        group: preferences,
        description: Platform.isAndroid
            ? _t('Idioma y tema', 'Language and theme')
            : _t(
                'Idioma, carrusel y animaciones de Inicio',
                'Language, carousel and Home animations',
              ),
        keywords: Platform.isAndroid
            ? 'tema theme pantalla oscuro dark light claro black negro sistema system'
            : _t(
                'rotación imágenes rendimiento económico equilibrado cinematográfico recomendaciones buscar',
                'rotation images performance economy balanced cinematic recommendations search',
              ),
        children: [
          if (!Platform.isAndroid)
            SettingsCategory(
              'previews',
              _t('Avances y sonido', 'Trailers and sound'),
              Icons.movie_outlined,
              () => [_previewSection()],
              description: _t(
                'Reproducción automática, sonido y duración de los avances',
                'Autoplay, sound and trailer duration',
              ),
              keywords:
                  'YouTube trailer tráiler autoplay inicio home fichas volume volumen',
            ),
        ],
      ),
      SettingsCategory(
        'appearance',
        _t('Apariencia', 'Appearance'),
        Icons.palette_outlined,
        () => [AppearanceSettings(es: _spanish)],
        group: preferences,
        description: Platform.isAndroid
            ? _t('Columnas del catálogo y paleta de colores', 'Catalog columns and color palette')
            : _t('Paleta de colores, fondo y columnas', 'Color palette, background and columns'),
        keywords: 'personalización acento colores cuadrícula densidad portadas columns grid colors customization $patternKeywords',
      ),
      SettingsCategory(
        'playback',
        _t('Reproducción', 'Playback'),
        Icons.play_circle_outline_rounded,
        () => [_videoSection(), _playbackOptions(), _sourceQualitySettings()],
        group: preferences,
        description: _t(
          'Reproductor, música, saltos y fuente de episodios',
          'Player, music, skips and episode source',
        ),
        keywords:
            'VLC mpv servidor video player calidad estabilidad datos automática manual favorito AniSkip intro introducciones créditos siguiente música music flotante floating minirreproductor PiP audio extensiones recuperar recovery',
        children: [
          if (!Platform.isAndroid)
            SettingsCategory(
              'shortcuts',
              _t('Atajos de teclado', 'Keyboard shortcuts'),
              Icons.keyboard_rounded,
              () => [_shortcuts()],
              description: _t(
                'Segundos que avanzas o retrocedes con cada tecla',
                'Time to skip forward or back with each key',
              ),
              keywords: 'saltos intervalos skip interval arrows flechas teclas',
            ),
          SettingsCategory(
            'reader',
            _t('Lectura', 'Reading'),
            Icons.auto_stories_outlined,
            () => [_readerSection()],
            description: _t(
              'Dirección de lectura de manga y cómics',
              'Reading direction for manga and comics',
            ),
            keywords: 'lector reader webtoon',
          ),
        ],
      ),
      SettingsCategory(
        'catalog',
        'settings.catalog-privacy'.i18n,
        Icons.privacy_tip_outlined,
        () => [
          _contentSection(),
          _catalogPermissions(),
          _recommendationsSection(),
        ],
        group: preferences,
        description: _t(
          'Música, filtros de contenido y permisos de los servicios',
          'Music, content filters and service permissions',
        ),
        keywords:
            'AnimeThemes temas openings endings NSFW adultos adult metadatos metadata motor unificado búsqueda AniList TMDB Jikan imágenes recomendaciones personalizadas reset recommendations',
      ),
      SettingsCategory(
        'storage',
        _t('Descargas', 'Downloads'),
        Icons.download_rounded,
        () => [_downloadSection()],
        group: preferences,
        description: _t(
          'Episodios guardados y espacio libre',
          'Saved episodes and free space',
        ),
        keywords:
            'disco carpeta offline almacenamiento sin conexión storage disk space folder cuota',
      ),
      SettingsCategory(
        'profiles',
        _t('Perfiles', 'Profiles'),
        Icons.account_circle_outlined,
        () => [ProfileSettings(es: _spanish)],
        group: personal,
        description: _t(
          'Perfil y biblioteca de tu cuenta',
          'Profile and account library',
        ),
        keywords:
            'nombre color avatar crear editar transferencia código privado biblioteca cifrada encrypted library device pairing profile',
      ),
      SettingsCategory(
        'account',
        _t('Cuentas vinculadas', 'Linked accounts'),
        Icons.link_rounded,
        () => [
          CommunitySettings(es: _spanish, panel: CommunityPanel.account),
          _trackingSection(),
          _metadataAccount(),
          _themesAccount(),
        ],
        group: personal,
        description: _t(
          'Google, Discord, AniList, TMDB y AnimeThemes',
          'Google, Discord, AniList, TMDB and AnimeThemes',
        ),
        keywords:
            'sesión cuenta social comunidad vincular tv televisor código link progreso automatico sincronizar lista tracking login logout progress',
        children: [
          SettingsCategory(
            'friends',
            _t('Amigos y visibilidad', 'Friends and visibility'),
            Icons.people_outline_rounded,
            () => [
              CommunitySettings(es: _spanish, panel: CommunityPanel.friends),
            ],
            description: _t(
              'Solicitudes, invitaciones y estado en línea',
              'Requests, invitations and online status',
            ),
            keywords:
                'comunidad social amistad agregar añadir enlaces privacidad online',
          ),
          if (discord)
            SettingsCategory(
              'discord',
              _t('Actividad en Discord', 'Discord activity'),
              Icons.sports_esports_outlined,
              () => [_discordSection()],
              description: _t(
                'Elige qué se muestra mientras ves un episodio',
                'Choose what others see while you watch',
              ),
              keywords:
                  'rich presence portada progreso título compartir cover sharing',
            ),
        ],
      ),
      SettingsCategory(
        'advanced',
        'settings.advanced'.i18n,
        Icons.settings_applications_outlined,
        () => const [],
        group: application,
        description: _t(
          'Configuración técnica y herramientas de mantenimiento.',
          'Technical settings and maintenance tools.',
        ),
        children: [
          SettingsCategory(
            'network',
            'settings.network-category'.i18n,
            Icons.language_rounded,
            () => [_networkSection(), if (!isStoreEdition) _extensionsSection()],
            description: isStoreEdition ? _t('Proxy y conexiones', 'Proxy and connections') : _t(
              'Proxy, conexiones y repositorio de extensiones',
              'Proxy, connections and extension repository',
            ),
            keywords:
                'user agent user-agent webview UA SOCKS proxy URL red preconexión simultáneas network concurrencia',
          ),
          SettingsCategory(
            'engine',
            _t('Vídeo y fuentes', 'Video and sources'),
            Icons.display_settings_outlined,
            () => [_videoTools(), _qualityTools()],
            description: _t(
              'Servidor BT, selección de vídeo y mediciones de calidad',
              'BT server, video selection and quality measurements',
            ),
            keywords:
                'vanguard compatibilidad compatibility anime4k 4k reescalado escalado upscaling gpu aceleración hardware software decodificación manifest comparar manifiestos análisis rendimiento local estadísticas calidad render torrents bitrate',
          ),
          SettingsCategory(
            'integrations',
            _t('Integraciones', 'Integrations'),
            Icons.key_rounded,
            () => [
              _personalTmdb(),
              if (discord) _discordSection(application: true),
            ],
            description: discord
                ? _t(
                    'Clave personal de TMDB e identificador de Discord',
                    'Personal TMDB key and Discord application ID',
                  )
                : _t('Clave personal de TMDB', 'Personal TMDB key'),
            keywords:
                'API token claves credenciales application ID developer portal credential personal',
          ),
          SettingsCategory(
            'indexes',
            _t('Datos del catálogo', 'Catalog data'),
            Icons.storage_outlined,
            () => [
              _offlineIdentitySettings(),
              _episodeCrosswalkSettings(),
              _ratingsSection(),
            ],
            description: _t(
              'Catálogo sin conexión, equivalencias e importación de valoraciones',
              'Offline catalog, episode mappings and rating imports',
            ),
            keywords:
                'IMDb Manami base de datos anime offline database Anime-Lists Fribb ratings actualizaciones índice JSON importar',
          ),
          SettingsCategory(
            'diagnostics',
            'settings.diagnostics-category'.i18n,
            Icons.bug_report_outlined,
            () => [
              _logsSection(),
              if (Platform.isLinux || Platform.isWindows) _debugSection(),
              _recommendationDiagnosticsSection(),
            ],
            description: _t(
              'Registros, depuración y evaluación de recomendaciones',
              'Logs, debugging and recommendation evaluation',
            ),
            keywords:
                'log exportar consola errores extension debug analytics clics estadísticas',
          ),
        ],
      ),
      SettingsCategory(
        'about',
        _t('Acerca de Eri', 'About Eri'),
        Icons.info_outline_rounded,
        () => [_updateSection(), _aboutSection(), _credits()],
        group: application,
        description: _t(
          'Versión, actualizaciones y créditos',
          'Version, updates and credits',
        ),
        keywords:
            'actualizar buscar actualizaciones update comprobar GitHub AGPL licencia colaboradores links enlaces atribución',
      ),
    ];
  }
}
