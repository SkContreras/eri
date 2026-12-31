<div align="center">
  <img src="assets/icon/sameeri.png" width="96" alt="">
  <h1>Sameeri · サメeri</h1>
  <p>Busca anime, manga y novelas en tus fuentes favoritas y retoma cada serie donde la dejaste.</p>
  <p><strong><a href="https://eri-watch-party.vercel.app/instalar">Descargar para Android, Windows y Linux</a></strong> · <a href="docs/discord.md">Eri en Discord</a> · <a href="https://eri-watch-party.vercel.app/">Explorar en la web</a> · <a href="#instalación">Instalación</a> · <a href="docs/extensiones.md">Añadir extensiones</a> · <a href="docs/microsoft-store.md">Edición para Microsoft Store</a> · <a href="https://github.com/SkContreras/eri/issues">Reportar un problema</a></p>
</div>

## Eri 0.1.30 · Android, Windows y Linux

**[Descargar la APK de Android](https://github.com/SkContreras/eri/releases/download/v0.1.30/Eri-0.1.30-Android.apk)** · [Comprobar SHA-256](https://github.com/SkContreras/eri/releases/download/v0.1.30/Eri-0.1.30-Android.apk.sha256) · [Guía para teléfonos y tabletas](docs/android-mobile.md)

En Android 7 o posterior, abre la APK y pulsa **Instalar**. El asistente te permite elegir el catálogo, añadir fuentes y configurar el reproductor. Para ver episodios necesitas una fuente compatible. Si ya usabas una versión de prueba, instala la actualización encima para conservar tus datos.

- Retoma tu episodio en **Continuar viendo** y elige si quieres saltar la introducción.
- Personaliza la paleta y activa los tráilers automáticos del carrusel.
- Crea una [sala con amigos](docs/watch-party.md) desde la barra superior. Cada participante necesita acceso al episodio.
- Las descargas HLS reintentan los fragmentos interrumpidos y muestran el progreso verificado.

[Notas de la versión 0.1.30](docs/releases/v0.1.30.md) · [Todos los archivos de la versión](https://github.com/SkContreras/eri/releases/tag/v0.1.30)

## Descargas de escritorio

**[Sameeri para Windows y Linux](https://github.com/SkContreras/eri/releases/latest)** incluye extensiones, descargas y el actualizador de escritorio. Aquí encontrarás las instrucciones para esta edición.

La **[edición de Microsoft Store](docs/microsoft-store.md)** tiene su propio perfil y conserva el catálogo de AniList y el reproductor. Comienza sin fuentes de reproducción preinstaladas. En Windows puedes usar el [instalador web de Microsoft](https://eri-watch-party.vercel.app/instalar) o consultar la [ficha en Microsoft Store](https://apps.microsoft.com/detail/9nsmfghqb282?hl=es-ES&gl=US).

Puedes [añadir Eri a tu cuenta de Discord](https://discord.com/oauth2/authorize?client_id=1581540769599193150&integration_type=1&scope=applications.commands) y probar `/eri ayuda`. Con `/eri anime` y `/eri episodio` puedes consultar una ficha ilustrada y abrir Eri. Usa `/eri sala` en tu servidor para encontrar salas activas o [vincular las tuyas](docs/discord.md#vincular-un-servidor). Los controles nuevos de Watch Party requieren una compilación compatible en ambos equipos.

![Descubrir con búsqueda en todas las fuentes, filtros y portadas de anime](docs/screenshots/descubrir.webp)

## Tu cuenta y la apariencia

Inicia sesión con Google o Discord en la app y en [Mis listas](https://eri-watch-party.vercel.app/listas). Eri recupera tu biblioteca, favoritos, historial y progreso automáticamente. Las descargas quedan en el equipo. Si otra persona usa el dispositivo, crea un perfil separado.

En Android abre **Más → Ajustes → Apariencia**. En escritorio abre **Ajustes → Apariencia**. La vista previa te permite comparar 4, 6 y 8 columnas, probar una paleta y elegir un acento sin salir de Ajustes. El catálogo web incluye los mismos controles en **Configuración**.

## Añadir extensiones

- **Desde el [catálogo de Eri](https://eri-watch-party.vercel.app/extensiones)**, elige **Instalar en Eri** o descarga el archivo. En **Instaladas** puedes consultar el último informe de cada equipo al [iniciar sesión](docs/cuentas-vinculadas.md).
- **Por chat**, comprueba quién te envió la tarjeta. Puedes pulsar **Revisar código** antes de **Instalar**.
- **Con una web o un vídeo**, abre **Extensiones → Agregar fuente** y pega la URL de un catálogo público, un vídeo MP4 o una lista HLS.
- **Con un archivo `.js`**, abre **Extensiones → Importar archivo JavaScript**. Elige el archivo local o importa su URL HTTPS directa.

Si publicas tus propias series, consulta la [guía para crear y compartir extensiones](docs/extensiones.md). Incluye un [ejemplo con dos temporadas](docs/ejemplos/mi-estudio.js) y un [prompt para adaptar el lector a tu web](docs/prompt-extension.txt).

## De la búsqueda al siguiente episodio

1. En **Descubrir**, escribe un título y filtra por formato o fuente.
2. Abre la ficha para elegir temporada, consultar episodios o guardar la serie en **Mi biblioteca**. Puedes ocultar las miniaturas que revelen detalles de la historia.
3. Vuelve a **Inicio → Continuar viendo** para retomar la reproducción. Si la fuente cambió y Sameeri no puede confirmar el episodio, te llevará a la ficha para elegirlo.

¿Solo tienes una imagen? Pégala con **Ctrl+V** en [Identificar anime](docs/anime-scene-identification.md) para buscar la serie y el episodio. Si tienes FFmpeg y ffprobe, también puedes importar un clip corto.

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

![Bienvenida ilustrada de Eri](assets/community/welcome.webp)

## Instalación

| Sistema | Última versión estable | Cómo usarla |
| --- | --- | --- |
| Android 7 o posterior | [APK universal](https://github.com/SkContreras/eri/releases/download/v0.1.30/Eri-0.1.30-Android.apk) | [Instalación y compatibilidad](docs/android-mobile.md) |
| Windows 10 y 11 · x64 | [Instalador EXE](https://github.com/SkContreras/eri/releases/latest) | Ejecuta el instalador y abre Sameeri desde Inicio. |
| Windows · x64 | [Edición portátil ZIP](https://github.com/SkContreras/eri/releases/latest/download/sameeri-windows-x86_64.zip) | Extrae la carpeta completa y abre `sameeri.exe`. El instalador registra los enlaces del navegador. |
| Linux · x86-64 | [Kit de instalación y actualización](https://github.com/SkContreras/eri/releases/latest/download/sameeri-linux-update-kit.tar.gz) | Incluye la aplicación, las extensiones y el lanzador. |

También puedes descargar el [paquete completo de Linux x86-64](https://github.com/SkContreras/eri/releases/latest/download/sameeri-linux-x86_64.tar.gz). Cada paquete incluye su archivo de comprobación por separado en [Releases](https://github.com/SkContreras/eri/releases/latest).

**Linux.** Cierra Sameeri y descarga el kit y su [archivo SHA-256](https://github.com/SkContreras/eri/releases/latest/download/sameeri-linux-update-kit.tar.gz.sha256) en la misma carpeta. Abre una terminal allí y ejecuta sin `sudo` lo siguiente.

```bash
sha256sum -c sameeri-linux-update-kit.tar.gz.sha256 &&
tar -xzf sameeri-linux-update-kit.tar.gz &&
bash sameeri-update/install-update.sh
```

Abre **サメeri** desde el menú de aplicaciones para usar tu perfil de Sameeri. Si actualizas, utiliza el mismo usuario y directorio de datos que en la instalación anterior.

## Fuentes y privacidad

[Política de privacidad](https://skcontreras.github.io/eri/privacidad/) · [Condiciones del servicio](https://skcontreras.github.io/eri/condiciones/)

Las extensiones determinan qué títulos y episodios están disponibles. Puedes usar el reproductor integrado, VLC o mpv. **Descargas** permite ver episodios sin conexión cuando la fuente lo autoriza.

En **Descubrir**, abre el engrane para decidir si quieres consultar AniList. Al activar esta opción, Sameeri envía títulos para completar fechas y géneros. Los permisos para recomendaciones, avances y música se gestionan por separado.

![Preferencias de Descubrir con la consulta de metadatos de AniList desactivada](docs/screenshots/preferencias.webp)

*Capturas de los componentes de escritorio de Sameeri con un catálogo de muestra. Las portadas y los resultados dependen de las fuentes activas.*

<details>
<summary><strong>Compilar desde el código fuente</strong></summary>

Usa la versión de Flutter indicada en [.fvmrc](.fvmrc). Desde la raíz del proyecto, ejecuta los comandos de tu plataforma.

**Linux** requiere Clang, CMake, Ninja y las bibliotecas de desarrollo de GTK 3, libmpv y WebKitGTK 4.1.

```bash
bash scripts/build-release.sh
bash install.sh build/linux/x64/release/bundle
```

**Windows** requiere Visual Studio 2022 con la carga de trabajo de desarrollo de escritorio con C++.

```powershell
powershell -NoProfile -File scripts/build-windows.ps1
```

[Diagnóstico de vídeo en Linux](docs/media-kit-linux.md) · [Uso de CPU y vídeo en Windows](docs/pruebas/cpu-windows/README.md) · [Avances integrados](docs/webview-core.md) · [Proveedores de descargas](docs/episode-download-provider-contract.md)

</details>

## Ajustes

El buscador abre secciones por nombre o función, incluso si escribes sin acentos. En escritorio, pulsa Escape para cerrar la búsqueda o volver a la categoría anterior.

- **Preferencias** reúne idioma, pantalla de inicio, reproducción, lectura, catálogo, privacidad y descargas.
- **Tu espacio** incluye perfiles y cuentas vinculadas. Desde allí puedes gestionar amigos y elegir qué compartir en Discord.
- **Aplicación** reúne las opciones técnicas en **Avanzado**. Las actualizaciones y los créditos están en **Acerca de Eri**.

## Diagnosticar una fuente en escritorio

1. En **Ajustes → Avanzado → Diagnóstico**, activa **Ventana de depuración**.
2. Selecciona la extensión y reproduce el fallo. En **Network**, pulsa **Copiar informe anónimo**.
3. Revisa el texto y adjúntalo a tu informe junto con el nombre de la fuente y la versión de Sameeri. La copia contiene estados HTTP, métodos y tiempos. Excluye direcciones, cabeceras, mensajes de error, cookies y contenido de las respuestas.

La [comprobación semanal de fuentes](.github/workflows/extension-health.yml) consulta novedades, una búsqueda y una ficha por extensión del índice oficial. La tabla del resumen de GitHub Actions separa los fallos de conexión, las respuestas HTTP y los datos incompletos. Si el sitio devuelve 401, 403 o 429, se omiten las consultas siguientes a esa fuente. Una restricción de red en el servidor de pruebas puede afectar solo a ese entorno.

## Comunidad y licencia

Para [informar de un error](https://github.com/SkContreras/eri/issues/new), incluye la versión de Sameeri, el sistema operativo y los pasos para reproducirlo. Oculta datos personales y credenciales en las capturas.

Sameeri deriva de [JiruHub](https://github.com/jephersonRD/JiruHub) y se distribuye bajo la [licencia GNU AGPL v3](LICENSE).
