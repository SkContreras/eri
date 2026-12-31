import 'package:flutter/material.dart';
import 'package:flutter_i18n/flutter_i18n.dart';
import 'package:jiruhub/edition.dart';

bool eriSpanish(BuildContext context) =>
    (FlutterI18n.currentLocale(context) ?? Localizations.localeOf(context))
        .languageCode ==
    'es';

enum GuideTopic {
  source,
  discover,
  library,
  achievements,
  downloads,
  player,
  identify,
  music,
  rooms,
  news,
  repository,
  account,
  preferences,
}

class GuideEntry {
  const GuideEntry(
    this.topic,
    this.icon,
    this.title,
    this.steps,
    this.button,
    this.path,
  );
  final GuideTopic topic;
  final IconData icon;
  final String title, button;
  final List<String> steps;
  final String path;

  bool matches(String term) {
    String fold(String value) => value
        .toLowerCase()
        .replaceAll('á', 'a')
        .replaceAll('é', 'e')
        .replaceAll('í', 'i')
        .replaceAll('ó', 'o')
        .replaceAll('ú', 'u');
    final terms = switch (topic) {
      GuideTopic.source =>
        'instalar enlace url extensión extension link install',
      GuideTopic.discover => 'play ver episodio servidor idioma buscar search',
      GuideTopic.library =>
        'favorito biblioteca guardar progreso historial history favorites',
      GuideTopic.achievements =>
        'logro medallas vitrina trofeo emblema insignia perfil portada achievements medals badges trophies showcase cover',
      GuideTopic.downloads => 'descargar descargas offline download mp4 hls',
      GuideTopic.player =>
        'resolución calidad imagen anime4k filtros video filters',
      GuideTopic.music =>
        'música canción opening ending temas playlist cola music',
      GuideTopic.identify => 'reconocer imagen captura screenshot',
      GuideTopic.rooms => 'sala amigos invitar juntos party room invite',
      GuideTopic.account => 'perfil cuenta contraseña sesión login account',
      GuideTopic.preferences =>
        'preferencias ajustes sonido autoplay privacidad previews',
      _ => '',
    };
    final text = fold([title, ...steps, button, terms].join(' '));
    return fold(term.trim()).split(RegExp(r'\s+')).every(text.contains);
  }
}

// Each action uses a real destination in this edition. Opening the guide
// never sends a query, enables a service or changes the viewing history.
List<GuideEntry> guideEntries({
  required bool es,
  required bool desktop,
  bool store = isStoreEdition,
}) {
  String t(String a, String b) => es ? a : b;
  final search = desktop ? t('Descubrir', 'Discover') : t('Buscar', 'Search');
  final library = desktop
      ? t('Mi biblioteca', 'My library')
      : t('Biblioteca', 'Library');
  return [
    GuideEntry(
      GuideTopic.source,
      Icons.add_link_rounded,
      t('Agregar una fuente', 'Add a source'),
      [
        t(
          'Una fuente conecta Eri con un catálogo de anime, manga o novelas. Solo necesitas una para empezar.',
          'A source connects Eri to an anime, manga or novel catalog. You only need one to get started.',
        ),
        if (!store)
          t(
            'Pulsa Agregar junto a un catálogo. Si ya está instalado, elige Activar o Abrir. También puedes usar tu propio enlace.',
            'Select Add next to a catalog. If it is already installed, select Enable or Open. You can also use your own link.',
          )
        else
          t(
            'Pega la dirección de un catálogo autorizado o un enlace MP4 o HLS. Revisa los datos antes de confirmar.',
            'Paste an authorized catalog address or an MP4 or HLS link. Check the details before confirming.',
          ),
        t(
          'Abre $search y escribe un título. Para cambiar tus fuentes, ve a Extensiones.',
          'Open $search and enter a title. To manage your sources, open Extensions.',
        ),
      ],
      t('Agregar fuente', 'Add source'),
      'source',
    ),
    GuideEntry(
      GuideTopic.discover,
      Icons.search_rounded,
      t('Buscar y reproducir', 'Search and play'),
      [
        t(
          'Escribe un título en $search. Puedes filtrar por anime, manga o novela.',
          'Enter a title in $search. Filter by anime, manga or novels.',
        ),
        t(
          'Abre la ficha de la obra. Para ver una serie, elige un episodio y, si se ofrece, un servidor y un idioma.',
          'Open the title. For a series, choose an episode and, when offered, a server and language.',
        ),
        t(
          '¿No hay resultados? Quita los filtros y revisa que tengas una fuente para ese tipo de contenido.',
          'Nothing found? Clear the filters and check that you have a source for this type of content.',
        ),
      ],
      t('Ir a $search', 'Open $search'),
      '/search',
    ),
    GuideEntry(
      GuideTopic.library,
      Icons.favorite_border_rounded,
      t('Guardar favoritos', 'Save favorites'),
      [
        t(
          'Elige un título en $search y añádelo a favoritos desde su ficha.',
          'Open a title in $search and add it to your favorites on its detail page.',
        ),
        t(
          'Lo encontrarás en $library. Para continuar un episodio que ya empezaste, vuelve a Inicio.',
          'Find it in $library. Return to Home to continue an episode you started.',
        ),
      ],
      desktop
          ? t('Abrir mi biblioteca', 'Open my library')
          : t('Abrir Biblioteca', 'Open Library'),
      '/favorites',
    ),
    GuideEntry(
      GuideTopic.achievements,
      Icons.emoji_events_outlined,
      t(
        'Ganar medallas y decorar tu perfil',
        'Earn medals and decorate your profile',
      ),
      [
        t(
          'Abre $library y pulsa el trofeo de Mi vitrina. Elige una pieza para ver su objetivo y progreso.',
          'Open $library and tap the My showcase trophy. Choose a piece to see its goal and progress.',
        ),
        t(
          'Usa Eri en días distintos y reproduce al menos el 80 % de cada episodio en el reproductor integrado o desde Descargas. No necesitas una racha.',
          'Use Eri on different days and watch at least 80% of each episode in the built-in player or Downloads. No streak required.',
        ),
        t(
          'Entra con la misma cuenta en cada dispositivo y pulsa Sincronizar y verificar logros en Mi vitrina. Mantén la conexión para sumar avances en Verificados. Los logros anteriores siguen en En este equipo.',
          'Sign in to the same account on each device and select Sync and verify achievements in My showcase. Stay connected for verified progress. Earlier achievements remain under This device.',
        ),
        t(
          'Activa Mostrar selección a amigos para compartir tus piezas verificadas. Solo tus amigos verán la selección y podrás ocultarla cuando quieras.',
          'Turn on Show pins to friends to share your verified selection with friends. You can hide it at any time.',
        ),
        t(
          'Destaca hasta tres piezas y elige un fondo. En Editar perfil, pulsa Elegir portada de logros y luego Usar portada. Tus amigos verán la imagen cuando guardes el perfil.',
          'Pin up to three pieces and choose a backdrop. In Edit profile, select Choose achievement cover and then Use cover. Friends see the image once you save the profile.',
        ),
      ],
      t('Abrir $library', 'Open $library'),
      '/favorites',
    ),
    GuideEntry(
      GuideTopic.downloads,
      Icons.download_outlined,
      t('Ver sin conexión', 'Watch offline'),
      [
        t(
          'Abre la ficha de una serie y pulsa el icono de descarga junto al episodio.',
          'Open a series and select the download icon by an episode.',
        ),
        t(
          'Espera a que aparezca en Completadas en Descargas. Desde ahí puedes reproducirlo sin conexión.',
          'Wait for it to appear under Completed in Downloads. Play it there without a connection.',
        ),
        t(
          'Si no está disponible, la fuente puede no ofrecer un enlace MP4 o HLS compatible. Prueba otra fuente autorizada.',
          'If unavailable, the source may not offer a compatible MP4 or HLS link. Try another authorized source.',
        ),
      ],
      t('Abrir Descargas', 'Open Downloads'),
      '/downloads',
    ),
    if (desktop)
      GuideEntry(
        GuideTopic.player,
        Icons.tune_rounded,
        t('Imagen y Anime4K', 'Picture and Anime4K'),
        [
          t(
            'En un episodio compatible, pulsa el botón de Anime4K para comparar la imagen original con la mejorada.',
            'In a supported episode, use the Anime4K button to compare the original and enhanced picture.',
          ),
          t(
            'La resolución indicada corresponde a la fuente. Si solo se restauran detalles, prueba la pantalla completa.',
            'The displayed resolution belongs to the source. If only restoration is active, try full screen.',
          ),
          t(
            'La mejora depende del tamaño del video y del equipo. Si el reproductor vuelve al original, el episodio puede seguir reproduciéndose.',
            'Enhancement depends on the video size and your device. Playback can continue on the original if needed.',
          ),
        ],
        t('Revisar ajustes', 'Review settings'),
        '/settings',
      ),
    GuideEntry(
      GuideTopic.identify,
      Icons.image_search_rounded,
      t('Identificar un anime', 'Identify an anime'),
      [
        t(
          'Elige una captura clara de la escena. Recorta los bordes y quita cualquier dato personal.',
          'Choose a clear frame from the scene. Crop borders and remove any personal information.',
        ),
        t(
          'Revisa el aviso sobre el envío de la imagen antes de buscar. Compara las coincidencias y abre el título que reconozcas.',
          'Read the image upload notice before searching. Compare matches and open the title you recognize.',
        ),
      ],
      t('Identificar anime', 'Identify anime'),
      '/identify',
    ),
    ...[
      GuideEntry(
        GuideTopic.music,
        Icons.library_music_outlined,
        t('Escuchar música', 'Listen to music'),
        [
          t(
            'Busca una canción, un anime o un artista. Abre un tema para reproducirlo o guárdalo con el corazón.',
            'Search for a song, anime or artist. Play a theme or save it with the heart.',
          ),
          t(
            'En la cola puedes elegir el siguiente tema. Si Eri avisa de una reproducción activa, cierra primero el episodio o el avance.',
            'Use the queue to pick the next theme. If Eri reports active playback, close the episode or preview first.',
          ),
        ],
        t('Abrir Música', 'Open Music'),
        '/music',
      ),
      GuideEntry(
        GuideTopic.rooms,
        Icons.groups_outlined,
        t('Ver en grupo', 'Watch together'),
        [
          t(
            'Toca el icono de sala en la barra superior y elige Crear una sala o Unirme para pegar una invitación.',
            'Select the room icon in the top bar and choose Host a room or Join to paste an invitation.',
          ),
          t(
            'Para ver algo con amigos, abre un episodio y pulsa el icono de grupo. Comprueba que todos tengan acceso al mismo episodio.',
            'To watch with friends, open an episode and press the group icon. Check that everyone has access to the same episode.',
          ),
        ],
        t('Unirse a sala', 'Join room'),
        'room',
      ),
      GuideEntry(
        GuideTopic.news,
        Icons.newspaper_outlined,
        t('Comunidad y noticias', 'Community and news'),
        [
          t(
            'Abre Comunidad para consultar las noticias y los temas del foro.',
            'Open Community to read the news and forum discussions.',
          ),
          if (desktop)
            t(
              'En la barra superior verás tus amigos, mensajes y notificaciones. Puedes iniciar sesión desde tu perfil cuando quieras participar.',
              'The top bar has your friends, messages and notifications. Sign in from your profile when you want to participate.',
            )
          else
            t(
              'Usa los filtros para ver solo noticias o busca un tema en el foro.',
              'Use the filters to show news only or search for a forum topic.',
            ),
        ],
        t('Abrir Comunidad', 'Open Community'),
        '/news',
      ),
    ],
    if (desktop) ...[
      if (!store)
        GuideEntry(
          GuideTopic.repository,
          Icons.inventory_2_outlined,
          t('Explorar el repositorio', 'Browse the repository'),
          [
            t(
              'El repositorio reúne extensiones para conectar otros catálogos. Usa solo extensiones de confianza.',
              'Repositories list extensions for connecting other catalogs. Only use extensions you trust.',
            ),
            t(
              'Revisa cada extensión antes de instalarla. En Extensiones puedes consultar las que tienes instaladas.',
              'Review an extension before installing it. View installed extensions in Extensions.',
            ),
          ],
          t('Ver repositorio', 'View repository'),
          '/extension_repo',
        )
      else
        GuideEntry(
          GuideTopic.repository,
          Icons.extension_outlined,
          t('Instalar extensiones', 'Install extensions'),
          [
            t(
              'Abre Extensiones y pulsa Ver catálogo. El enlace de Sameeri ya está listo.',
              'Open Extensions and select Browse catalog. The Sameeri link is ready to use.',
            ),
            t(
              'Busca por nombre o tipo. Usa Revisar para leer el código. Si confías en el origen, pulsa Instalar.',
              'Search by name or type. Choose Review to read the code. If you trust the source, select Install.',
            ),
            t(
              'Cuando veas Instalada, cierra el catálogo. En Extensiones puedes activar o desactivar la fuente.',
              'When you see Installed, close the catalog. You can enable or disable the source in Extensions.',
            ),
          ],
          t('Ver catálogo', 'Browse catalog'),
          'store-catalog',
        ),
    ],
    ...[
      GuideEntry(
        GuideTopic.account,
        Icons.person_outline_rounded,
        t('Cuenta y perfil', 'Account and profile'),
        [
          t(
            'Puedes explorar Eri sin crear una cuenta. Selecciona tu avatar para acceder a las funciones sociales.',
            'You can explore Eri without an account. Select your avatar for social features.',
          ),
          t(
            'Abre la sección de cuenta en Ajustes para revisar tus opciones.',
            'Open the account section in Settings to review your options.',
          ),
        ],
        t('Ver mi cuenta', 'View my account'),
        '/settings?section=account',
      ),
    ],
    GuideEntry(
      GuideTopic.preferences,
      Icons.settings_outlined,
      t('Personalizar Eri', 'Customize Eri'),
      [
        t(
          'Abre General para cambiar el idioma de la aplicación.',
          'Open General to change the app language.',
        ),
        t(
          'En Apariencia puedes ajustar los colores y el número de columnas del catálogo.',
          'Open Appearance to adjust the colors and the number of catalog columns.',
        ),
        if (desktop)
          t(
            'En General revisa la privacidad, las recomendaciones y el sonido de los avances. El perfil Económico desactiva los avances integrados.',
            'Review privacy, recommendations and preview sound under General. The Economy profile disables embedded previews.',
          ),
      ],
      t('Abrir Ajustes', 'Open Settings'),
      '/settings',
    ),
  ];
}
