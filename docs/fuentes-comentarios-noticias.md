# Fuentes, comentarios y noticias de Eri

Revisión del 15 de diciembre de 2026. Estas mejoras corresponden a la versión 0.1.16. Actualiza también las extensiones instaladas desde su repositorio.

## Qué puede cambiar cada persona

- En **Extensiones → Ajustes de la extensión**, «Usar icono local» reemplaza el favicon por un símbolo incluido en Eri. Una extensión desactivada conserva el símbolo local en la lista de instaladas.
- En **Servidor**, el nombre completo de cada opción distingue, por ejemplo, SUB · HLS de DUB · HLS. La estrella guarda el favorito por paquete y dominio. Marcarlo de nuevo o usar «Olvidar servidor favorito» elimina la preferencia. El cambio de servidor actual se hace pulsando su nombre.
- El reproductor nativo busca el favorito cuando la extensión lo anuncia. Si el favorito desaparece, rige la selección de la fuente. Una vez elegido un grupo, los reintentos automáticos de ese selector se limitan al mismo audio. El reproductor web del sitio puede tener controles propios.
- En **Comunidad y noticias**, el muro intercala los medios con las publicaciones. Las propias, las de amigos y las de personas seguidas aparecen primero entre las publicaciones cargadas. La búsqueda, los filtros y los temas se calculan sobre el contenido disponible. «Cargar más» amplía la selección.
- En **Debates y tendencias** se puede conversar y abrir publicaciones. El botón de comentarios del reproductor abre el hilo del episodio identificado. En escritorio queda a la derecha en ventanas amplias y debajo del video en las demás. En Android se accede desde el menú del episodio.

Las amistades se confirman en el servidor. Seguir a una persona solo cambia el orden y los filtros de este dispositivo. Las preferencias se separan por perfil e identidad social. Para dejar de seguir a alguien, abre **Gestionar fuentes**. Los guardados conservan el identificador de cada publicación, o el título y enlace de la noticia. Una publicación retirada deja de estar disponible. Los enlaces de noticias se pueden abrir en el navegador o consultar en la aplicación cuando el medio ofrece texto legible.

El muro necesita [la migración de identidades](../supabase/migrations/20261215150000_community_feed.sql) para distinguir amistades y personas seguidas. Si el servidor sigue en la versión anterior, se pueden consultar las publicaciones y los medios. Los nombres visibles pueden repetirse, por lo que no se usan para deducir la identidad.

## Las diez extensiones del índice

Las opciones de servidor dependen del episodio. La columna de reproducción diferencia lo visto en las páginas enlazadas de lo que reconoce el código. Las rutas de iconos son relativas al origen indicado. La [comprobación de iconos](https://github.com/SkContreras/eri/actions/runs/49558532479/job/152591549142) leyó la firma de los archivos PNG e ICO. El verificador de catálogos y capítulos no reproduce videos.

| Sitio y muestra | Cómo se organizan los capítulos y las fuentes | Icono |
| --- | --- | --- |
| [AnimeAV1](https://animeav1.com/media/mahou-shoujo-ikusei-keikaku-restart/11) | Episodios numerados. La muestra tenía HLS, Voe, Byse y MP4Upload en SUB. El adaptador lee las filas de idioma de cada episodio, incluido DUB. UPNShare solo aparece si llega entre los servidores anunciados. Los servidores repetidos se distinguen por número. | /favicon.png · PNG |
| [AnimeFenix](https://ww1.animefenix.vip/ver/psyren-8-DyhQ) | La ficha enumera número y código de la ruta. Las opciones tienen nombre propio. El adaptador reconoce, entre otros, Voe, FileMoon, MP4Upload y Streamtape. Conserva alternativas con el mismo nombre. | ww1.animefenix.vip/cdn/img/favicon.ico · ICO |
| [AnimeX](https://animex.one/anime/dan-da-dan-season-2-185660) | La API indica disponibilidad por episodio con hasSub y hasDub. Si llegan dos filas para el mismo número, se combina la información. El idioma concreto se elige en el sitio. | /icons/ios/180.png · PNG |
| HentaiLA | Se verificaron el catálogo y la estructura de la ficha sin abrir videos. Usa enlaces numerados, YourUpload y MP4Upload. Se conserva el filtro de contenido. | /favicon.ico · ICO |
| [JiruHub Latino](https://www.1024terabox.com/) | El catálogo separa temporadas o un grupo de capítulos. Se conservan el nombre y enlace publicados, con número solo para etiquetas inequívocas. MP4 directo o TeraBox según la entrada. El nombre de la extensión no certifica el idioma de cada archivo. | [Icono del proyecto](https://raw.githubusercontent.com/jephersonRD/JiruHub/main/icons/app.png). El alojamiento no declaró uno propio del mismo origen. |
| [JKAnime](https://jkanime.net/psyren/8/) | Numeración y páginas de miniaturas. El adaptador diferencia los reproductores JKPlayer anunciados con «Opción 1», «Opción 2», etc. Solo etiqueta audio explícito. Se separan las descargas del selector de reproducción. | /favicon.ico · conservado, la portada respondió 403 al verificador |
| [Katanime](https://katanime.net/capitulo/tensei-kizoku-kantei-skill-de-nariagaru-3rd-season-12/) | Capítulos paginados. La web mostró Mega, VOE, FileMoon, Mp4Upload, Streamtape, LuluStream, Hexupload, Doodstream y Mediafire. El adaptador solo intenta MP4Upload en el idioma predeterminado y ofrece la página para las demás opciones. | /favicon.ico · conservado, la portada respondió 403 al verificador |
| [MangaDex](https://mangadex.org/) | Lector de capítulos por idioma de traducción. Conserva el orden configurable del lector. La imagen de marca procede del sitio, aunque la extensión consulte el subdominio de la API. | mangadex.org/pwa/icons/icon-180.png · PNG |
| [TioAnime](https://tioanime.com/ver/psyren-8) | Enlaces de episodios y lista de servidores de video. Se conservan espejos distintos con un mismo nombre. El idioma de la tabla de descarga solo describe esa descarga. | /assets/img/icon-32x32.png · PNG |
| TioHentai | Se verificaron el catálogo y la estructura de la ficha sin abrir videos. La lista de servidores distingue espejos por URL y conserva su nombre. Se mantiene el filtro de contenido. | /assets/img/icon-32x32.png · PNG |

En la [primera prueba de los diez adaptadores](https://github.com/SkContreras/eri/actions/runs/49558532479/job/152591550095), siete completaron novedades, búsqueda y ficha. JKAnime y Katanime devolvieron HTTP 403 al consultar el catálogo. AnimeFenix pudo buscar y abrir una ficha, pero falló la consulta de novedades con el parámetro redundante `?pag=1`. Se cambió la primera solicitud al [directorio canónico](https://ww1.animefenix.vip/animes) y se mantuvo el número de página desde la segunda. [Repetición con la ruta corregida](https://github.com/SkContreras/eri/actions/runs/49559685529).

Fuera del índice, [AnimeYT](https://animeyt.cc/116587/anime/seitokai-ni-mo-ana-wa-aru-capitulo-1/) conserva su reproductor web. Su portada también devolvió 403 al verificador. Animación libre es la fuente de prueba de cortos con licencia abierta y permanece oculta.

## Conversación de cada episodio

La referencia aportada muestra el comentario y sus respuestas junto al video. [JKAnime](https://jkanime.net/psyren/8/) distingue la conversación global de los comentarios, [AnimeYT](https://animeyt.cc/116587/anime/seitokai-ni-mo-ana-wa-aru-capitulo-1/) ofrece orden y aviso de spoilers y [Disqus](https://help.disqus.com/en/articles/1717240-sorting-comments) distingue varios criterios de orden.

Eri usa los datos que ya aporta su servicio. «Recientes» conserva el orden del servidor y «Más respuestas» compara los mensajes cargados. El signo + indica que quedan mensajes por cargar. Las respuestas se pueden desplegar, cerrar y paginar sin abandonar el episodio. Se conserva el borrador y el identificador del envío si hay un error. Los comentarios con el prefijo [spoiler] quedan ocultos hasta que se pulsen en esta versión. Los clientes anteriores pueden mostrar el texto directamente.

El hilo usa el identificador de AniList y el número del episodio. Los episodios ambiguos, sin identificar o de fuentes para adultos quedan fuera del acceso desde el reproductor. Las imágenes siguen disponibles para publicaciones. Las valoraciones públicas corresponden a la obra.

## Noticias de anime en español

[El registro de noticias](../extensions/news.json) define los selectores, los orígenes de imágenes y el tamaño de cada tanda. Las solicitudes usan un cliente independiente de las sesiones de video. Eri no ejecuta código del sitio.

El muro consulta las portadas cada 15 minutos con la pestaña visible y la aplicación activa. Al volver, consulta cada medio seleccionado si han pasado al menos 5 minutos desde el último intento. También puedes pulsar «Actualizar». Si un medio falla, conserva los artículos cargados y la hora de su última consulta correcta. El encabezado indica la consulta correcta más reciente entre los medios visibles. Puedes revisar la hora de cada uno en «Gestionar fuentes».

Si estás leyendo más abajo o tienes una búsqueda activa, pulsa «Ver noticias nuevas» para incorporar los titulares pendientes y volver al principio. Las novedades dependen de lo que publique cada medio.

Eri combina los artículos por fecha, descarta enlaces repetidos y conserva la copia más reciente de titulares largos iguales tras normalizar acentos, signos y mayúsculas. Los artículos sin fecha se muestran al final. «Priorizar sin leer» da preferencia a lo pendiente dentro de cada día local. Desactívalo para ver el orden cronológico estricto. El orden se conserva al cerrar una noticia hasta actualizar o cambiar de filtro.

El lector marca el artículo como leído cuando obtiene texto o se abre el original. El menú de la tarjeta permite cambiar la marca. El perfil local guarda hasta 500 identificadores de lectura calculados a partir de los enlaces, sin almacenar el texto de los artículos.

| Medio | Lectura | Navegación e icono |
| --- | --- | --- |
| [SomosKudasai](https://somoskudasai.com/) | Enlaces en h2 y h3 de cada artículo. Se descartan enlaces duplicados y ajenos al medio. | Tandas de 12 sobre la portada ya cargada. /page/2/ devolvió 404. [PNG de 180 px](https://somoskudasai.com/assets/img/favicon180x180.png). |
| [Ramen Para Dos](https://ramenparados.com/anime/) | Sección Anime. Titulares en h3 e imágenes en data-img-url. | Tandas de 12 sobre la portada. |
| [ANMO Sugoi](https://anmosugoi.com/categoria/noticias/anime/) | Categoría de noticias de anime. Tarjetas de lista y cuadrícula. | Tandas de 10 sobre la portada. |
| [Areajugones](https://areajugones.sport.es/anime/) | Titulares en h2 dentro de enlaces a la sección de anime. | Tandas de 12 sobre la portada. |
| [Okami Sama TV](https://okamisamatv.com/category/noticias-anime/) | h3 dentro de article.latest-posts-list. | Páginas de 10. Solo se avanza si la página actual enlaza con la siguiente de la categoría. [PNG de 180 px](https://okamisamatv.com/wp-content/uploads/2026/02/cropped-logo-okami-Post-para-Instagram-Cuadrado-1-2-180x180.png). |

## Cómo repetir las comprobaciones

- Ejecutar `node --test test/url_source_adapters.test.cjs` y `node test/verify_discover_ext.cjs` para probar adaptadores sin consultar servidores de video.
- Ejecutar `flutter test test/community_wall_test.dart test/server_choices_test.dart test/community_forum_test.dart test/news_extension_test.dart test/desktop_side_rail_test.dart test/retained_tabs_test.dart` para probar navegación, selección, hilos y titulares sin red.
- Al ejecutarlo de forma manual, el flujo «Revisar iconos y fuentes de noticias» comprueba los iconos públicos y activa las pruebas en vivo con ERI_CHECK_NEWS=1. El flujo «Comprobar fuentes de Sameeri» examina catálogos, búsquedas y fichas con QuickJS. Se respeta cualquier bloqueo del sitio.
