# Historial de Eri

[Volver a la guía de instalación](README.md#instalación) · [Todas las versiones y sus archivos](https://github.com/SkContreras/eri/releases)

## Notas de versión

- [0.1.31 · Lectura, fuentes de manga y Android](docs/releases/v0.1.31.md)
- [0.1.30 · Android, reproducción y salas](docs/releases/v0.1.30.md)
- [0.1.29 · Ficha de anime y episodios](docs/releases/v0.1.29.md)
- [0.1.28 · Vídeo y restauración](docs/releases/v0.1.28.md)
- [0.1.27 · Inicio y reproducción en Windows](docs/releases/v0.1.27.md)

Para las demás versiones, consulta [GitHub Releases](https://github.com/SkContreras/eri/releases).

## Cambios en 0.1.20

- **Para ti** muestra la ficha al seleccionar una portada. Puedes consultar la sinopsis mientras se buscan episodios o agregar tu primera fuente sin perder el título.
- Desde la compilación 19 puedes [compartir tu archivo JavaScript por chat](docs/extensiones.md#compartir-por-chat) sin publicarlo en GitHub. En ambas ediciones, el destinatario puede revisar el código e instalarlo desde la tarjeta. Eri verifica la integridad del archivo antes de guardarlo.
- El reproductor reconoce más listas de servidores y busca vídeo HLS y MP4 antes de mostrar el reproductor web.
- En **Ajustes → Cuentas vinculadas → TMDB**, pulsa **Usar Eri** para activar la información de las series. Si prefieres usar tu propia clave, puedes guardarla en **Avanzado → Integraciones**.

## Cambios en 0.1.19

- En **Música**, las portadas se conservan al abrir los tres puntos y el menú se cierra al cambiar de pantalla. **Compartir** permite enviar una canción por chat o copiar un enlace desde la cola, la galería, la ficha y los controles de reproducción.
- El **chat** distingue las invitaciones enviadas y recibidas y abre los enlaces de Eri dentro de la aplicación. Las extensiones compatibles tienen una tarjeta con el botón **Instalar**.
- **Agregar fuente** reconoce más directorios y catálogos con episodios publicados en varias partes del HTML. [Consulta los formatos compatibles](docs/url-source-imports.md).
- La [edición de Microsoft Store](docs/microsoft-store.md) usa un lector genérico y permite instalar archivos recibidos por chat.

## Cambios en 0.1.18

- **Windows** comprueba si el adaptador gráfico es físico al arrancar. El modo Automático evita la emulación de GPU con WARP y la interfaz deja de dibujar fondos tapados durante la reproducción. [Mediciones y pruebas](docs/pruebas/cpu-windows/README.md).
- En **Inicio → Animes anunciados**, haz clic en una portada para consultar el estreno, el reparto, la producción y los avances disponibles. Puedes compartir la ficha, añadir el anime a tu lista y activar un recordatorio.
- La [calidad automática](docs/reproduccion-adaptativa.md) responde al ancho de banda y conserva el búfer en listas HLS compatibles. Las [descargas](docs/episode-downloads.md) verifican los fragmentos guardados antes de reanudarse.

## Cambios en 0.1.17 · preliminar

- La **[página del episodio](docs/reproduccion-0.1.17.md)** reúne el reproductor, las fuentes, los capítulos vistos y los comentarios. AniSkip ofrece saltos con una cuenta de cinco segundos que puedes cancelar. Puedes ajustar cada automatismo en **Ajustes → Reproducción y lectura**.
- La **[biblioteca de música](docs/anime-detail-music.md)** incluye galerías de AnimeThemes, temporada actual, artistas, estudios, canciones relacionadas, listas y favoritos. Al cambiar de pestaña puedes seguir con vídeo flotante o solo audio, o pausar la música. Si AnimeThemes tarda, Eri consulta el respaldo y conserva las canciones reproducibles.
- Puedes abrir la **ficha del anime** desde una canción o un mensaje, compartirla en tu biografía y acceder a las plataformas oficiales disponibles. Las salas separan las acciones de unirse y crear.
- Puedes **[compartir extensiones](docs/extension-engine.md#compartir-extensiones)** del catálogo y fuentes públicas creadas en Eri.
- **Favoritos y progreso** siguen la temporada elegida. Quitar una temporada conserva las demás. Si falta el identificador, puedes confirmar el vínculo con AniList antes de agrupar las tarjetas.
- **Inicio, Descubrir e Historial** respetan los vínculos manuales y distinguen temporadas. La vista previa y el clic usan las mismas reglas de selección. El filtro «En curso» conserva las temporadas pendientes.
- **Descargas y reproducción** conservan el avance parcial si falta espacio al reanudar. Las mediciones recientes vuelven a influir en la selección de fuentes.
- **Linux** comprueba el espacio disponible antes de abrir la base de datos y muestra cómo volver a iniciar Eri si el disco está lleno.

## Cambios en 0.1.16

- **Comunidad y noticias** reúne las publicaciones y las noticias de SomosKudasai, Ramen Para Dos, ANMO Sugoi, Areajugones y Okami Sama TV. El muro consulta los medios visibles cada 15 minutos y al volver si pasaron al menos 5 minutos desde la última consulta. Puedes elegir fuentes, buscar, guardar y leer artículos dentro de Eri. Los guardados, las lecturas y los seguimientos son locales. Los filtros de amigos y seguidos requieren que el servicio de Comunidad tenga la actualización del muro.
- **Comentarios** abre la conversación del episodio identificado, con respuestas desplegables y opción de ocultar spoilers.
- **Extensiones** permite elegir iconos locales y recordar un servidor por fuente. El selector separa el audio cuando el sitio lo identifica. [Consulta los medios y las fuentes compatibles](docs/fuentes-comentarios-noticias.md).
- **Ajustes → Cuentas vinculadas** reúne AniList, el acceso social con Google o Discord y TMDB opcional. «Pegar y vincular» facilita el acceso a AniList en escritorio. Las credenciales personales utilizan el llavero del sistema. El catálogo básico funciona sin clave de TMDB. [Detalle de acceso y disponibilidad](docs/cuentas-vinculadas.md).

## Cambios en 0.1.15

- **Inicio** conserva las tarjetas de continuaciones al votar o calificar una serie. Al ocultar una sugerencia, se retira de la fila aunque el servicio tarde en responder.
- **Descubrir** conserva las fichas válidas y permite reintentar solo las consultas incompletas de AniList. Las coincidencias de distintas fuentes conservan sus enlaces. Una temporada anunciada ya no altera la numeración de las temporadas completas.
- **Repositorio de extensiones** comprueba la huella SHA-256 de cada archivo del índice oficial. Si el índice no responde o aún carece de huellas, muestra las copias incluidas en la aplicación. Los repositorios personalizados se conservan.
- **Salas** espera a que todos los participantes estén listos y recupera la sincronización al reconectar. **Comunidad** mantiene los borradores al visitar un perfil y evita duplicar un mensaje al reintentar.

Para probar los paquetes antes de su publicación, abre [las compilaciones de escritorio](https://github.com/SkContreras/eri/actions/workflows/build-desktop-test.yml), elige una ejecución correcta y comprueba la versión en `build-info.json`. GitHub requiere iniciar sesión para descargar artefactos. Las descargas de la tabla enlazan a la versión estable publicada.

## Novedades de la versión 0.1.14

- Entra con Google desde la bienvenida o elige **Explorar sin cuenta**. En la barra de arriba, abre tu [perfil](docs/community.md), las notificaciones, los mensajes y las solicitudes de amistad.
- Elige avatar, portada, biografía y hasta ocho animes favoritos. Con **Copiar enlace** puedes compartir tu alias sin revelar el código privado de [sincronización de la biblioteca](docs/profiles.md).
- Pulsa **Unirse a sala** desde Inicio. [Watch Party](docs/watch-party.md) sigue la ficha y el episodio del anfitrión y espera a que el grupo esté listo. Usen la misma fuente compatible y actualicen todos a 0.1.14 o posterior.
- En el reproductor nativo, ajusta el encuadre, la iluminación, los controles y los subtítulos. Puedes activar Discord Rich Presence y revisar qué actividad has enviado.
- En la [web de Eri](https://eri-watch-party.vercel.app/) puedes buscar anime, guardar títulos en el navegador, consultar listas públicas de AniList y abrir invitaciones en la aplicación instalada.
