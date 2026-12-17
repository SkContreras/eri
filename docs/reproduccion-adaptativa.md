# Reproducción de episodios en escritorio

El menú de calidad muestra el decodificador que usa mpv, el tiempo de arranque, los segundos de video almacenados y los descartes de decodificación y salida. Una propiedad ausente se omite. El valor de inicio mide desde la llamada al reproductor hasta que hay dimensiones de video y avance de posición. Excluye la extracción del enlace, la comprobación del host, la preparación de las listas HLS y la presentación de la textura en el monitor. Los cambios de calidad y los episodios segmentados se muestran sin esa medición.

Cuando está habilitada la consulta de calidad, Eri consulta la lista maestra al abrir una fuente HLS. Reutiliza la lista si ya se obtuvo durante la selección del episodio. Solo publica las calidades de la fuente que consigue abrir. La consulta tiene un límite de dos segundos y 256 KiB. Los perfiles Calidad y Ahorro de datos pueden consultar primero la lista para abrir directamente una variante fija.

## Calidad automática en HLS

En el reproductor nativo, **Auto (HLS)** elige la calidad según la reserva de video y la velocidad de descarga. El indicador muestra la resolución decodificada. Elegir una calidad fija detiene el ajuste. Para recuperarlo, selecciona **Auto (HLS)** en el mismo menú.

Eri mide cada segundo la entrada de datos y el video disponible. Una media móvil exponencial rápida detecta las caídas de velocidad y otra más lenta evita que un pico breve provoque una subida. Para decidir se usa la menor de las dos estimaciones. Eri también mide cuánto crece la reserva entre lecturas, porque el reproductor puede llenar el búfer y detener las descargas antes de la siguiente medición. Una lectura de cero con el búfer lleno es normal.

| Decisión | Automático | Estabilidad |
| --- | --- | --- |
| Umbral de bajada | 6 s | 8 s |
| Reserva mínima para subir | 15 s | 20 s |
| Margen de velocidad para subir | 30 % | 60 % |
| Muestras activas mínimas antes de subir | 12 | 20 |

Los tiempos representan segundos de visualización. A 2×, la subida en Automático exige al menos 30 segundos de video precargado.

- Si la reserva está cayendo y cruza el umbral, Eri pide una calidad inferior en esa lectura. Al iniciar o saltar a otra posición espera a confirmar la tendencia. Busca la variante inferior más alta que quepa en el 80 % de la capacidad estimada, o el 70 % en Estabilidad. Si ninguna cabe, prueba la más ligera.
- Si el motor mantiene el búfer lleno con lecturas pequeñas, Eri deja que baje hasta la reserva de subida y mide la velocidad al recargarlo. Esto evita confundir la velocidad de reproducción con la de la red.
- Para subir exige tres lecturas de transferencia con margen suficiente o dos recargas rápidas separadas, además de la reserva mínima. Sube un nivel por vez. Una pausa, un salto o un cambio de velocidad reinicia las mediciones.
- Si se usa el cambio de pistas nativo, Eri selecciona el audio y el video del mismo programa. Si el motor rechaza el cambio o la posición deja de avanzar durante tres comprobaciones, intenta restaurar las pistas anteriores y suspende los cambios automáticos en esa reproducción. La recuperación de servidores sigue disponible.

### Cómo se aprovecha el video ya cargado

Cuando las calidades están sincronizadas, Eri presenta a mpv una sola lista de reproducción. Al bajar o subir la calidad, cambia los próximos fragmentos que pedirá al servidor. Mientras llegan, mpv sigue reproduciendo el audio y el video que ya tenía en el búfer. La nueva resolución se ve al llegar al primer fragmento de esa calidad. Por eso puede tardar varios segundos en aparecer, especialmente con la reserva llena.

Este método requiere que esté habilitada la consulta de calidad y que el episodio tenga entre dos y seis variantes independientes del mismo origen, sin cifrado, en MPEG-TS (`.ts`) con H.264 SDR y AAC. Eri comprueba la secuencia y los tiempos de las listas. Antes de entregar cada fragmento comprueba el fotograma clave, las marcas de tiempo de audio y video y la configuración del audio. Si el cambio falla, puede volver a pedir ese mismo fragmento una vez en la última calidad verificada.

La preparación puede añadir hasta 700 ms de espera por la lista maestra y 1,2 s por las listas de variantes, que se consultan en paralelo. Si se agota el tiempo, las listas son incompatibles o el reproductor rechaza la apertura, Eri abre la fuente original. Las listas fMP4, HEVC o AV1 conservan el método nativo, que puede causar una pausa al cambiar de pista. Si la conexión no sostiene ni la calidad más baja, el búfer puede agotarse con cualquiera de los dos métodos.

La lista temporal solo está disponible en `127.0.0.1` con una ruta aleatoria por sesión. Contiene índices de fragmentos. Las direcciones y cabeceras del proveedor se usan únicamente para consultar el origen verificado, sin seguir redirecciones. Eri mide esas descargas para ajustar la reserva y la calidad. Admite hasta tres solicitudes simultáneas de 8 MiB por fragmento, además del búfer del reproductor. Cierra la sesión al cambiar de fuente o episodio y al salir del reproductor.

### Compatibilidad

Se necesita un episodio con duración conocida y al menos dos variantes independientes del mismo origen con tasas distintas dentro del códec activo. Si una lista combina H.264, HEVC y AV1, Eri conserva el decodificador que ya funciona, el idioma del audio y el rango dinámico. Cuando varios códecs anuncian la misma tasa, se requieren identificadores de programa para emparejar sus pistas. Las listas con grupos externos, las selecciones manuales, los recortes, las salas compartidas, DLNA y los reproductores web conservan su gestión habitual.

Eri puede reproducir segmentos MPEG-TS y fMP4 que entrega el proveedor. La duración de los segmentos, la codificación por escena, las listas de fotogramas clave, la disponibilidad de HTTP/3 y la ubicación de la CDN dependen del origen. LL-HLS se orienta a emisiones en directo.

## Cómo se ajusta la precarga

En HLS automático compatible, Eri solicita normalmente 25 segundos de reserva, 30 en una red inestable y 20 si se activa Auto desde el perfil Ahorro de datos. Conserva el objetivo mayor del perfil Estabilidad. Al reproducir más rápido adapta la cantidad de video solicitado hasta un máximo de 90 segundos de contenido. Conserva los límites de memoria, que pueden acortar la reserva real. Por debajo de la calidad máxima, el motor puede reanudar las descargas en ráfagas cuando quedan diez segundos de visualización. Se reutilizan las transferencias del reproductor, sin abrir conexiones de prueba para descargar fragmentos duplicados.

La tabla recoge los límites generales de escritorio antes de aplicar el ajuste de HLS. Durante la adaptación se mantienen como mínimo los objetivos normales incluso cuando la red es rápida. La medición se detiene al pausar, cerrar o cambiar de fuente.

| Modo | Precarga normal | Red rápida | Red inestable | Retroceso |
| --- | --- | --- | --- | --- |
| Automático, favorito o manual | 32 MiB y 20 s | 20 MiB y 12 s | 48 MiB y 30 s | 6 MiB |
| Ahorro de datos | 12 MiB y 10 s | 8 MiB y 6 s | 12 MiB y 15 s | 3 MiB |
| Estabilidad | 64 MiB y 45 s | 39 MiB y 27 s | 64 MiB y 45 s | 8 MiB |
| Calidad | 64 MiB y 24 s | 39 MiB y 15 s | 64 MiB y 36 s | 12 MiB |

Los límites corresponden a paquetes comprimidos. El uso total de RAM también incluye las superficies del decodificador, el renderizado y la interfaz.

- Fuera del ajuste automático de HLS, dos muestras con una entrada del doble del consumo y al menos cuatro segundos efectivos disponibles reducen la precarga. Después de una interrupción se exigen tres muestras.
- Una interrupción o dos muestras con menos de dos segundos disponibles y menos del 115 % del consumo activan el perfil de red inestable. Una pausa en la descarga con el búfer lleno es normal en HLS.
- La espera de recuperación se ajusta a 0,3 s, 0,75 s o 1,5 s. La precarga inicial solo se solicita tras detectar una red inestable en el mismo origen. Cambiar de origen descarta esa estimación. El historial desaparece al cerrar el reproductor.

## Medición local del 12 de diciembre de 2026

Se hicieron tres ejecuciones por versión en Linux con Flutter 3.50.1, libmpv 0.40 y salida virtual. FFmpeg generó el mismo clip H.264 de 160 × 90 a 24 fps con audio AAC para MP4 y HLS. Un servidor HTTP local entregó los archivos. La referencia fue el commit `bc40801` con un cronómetro alrededor de la apertura.

| Formato | Referencia en ms | Con eventos en ms | Mediana anterior | Mediana nueva |
| --- | --- | --- | --- | --- |
| MP4 | 108, 107, 105 | 76, 75, 40 | 107 ms | 75 ms |
| HLS | 141, 134, 121 | 67, 36, 36 | 134 ms | 36 ms |

El cambio elimina la espera hasta la siguiente consulta de 100 ms. Las cifras describen la detección del arranque en esta prueba breve. La latencia de Internet y el instante del primer cuadro visible requieren mediciones independientes.

La prueba adicional de 1080p a 60 fps pidió `auto-copy`. Sin GPU disponible, mpv usó CPU y registró cero descartes de decodificación y salida en cinco segundos. La prueba de subtítulos compara los píxeles del mismo cuadro pausado con y sin ASS incrustado, ASS externo o SSA externo. La preparación del archivo local se ejecuta en un isolate de Dart y mpv compone las pistas con libass en sus hilos nativos. SRT y VTT mantienen el estilo de Flutter.

## Prueba de adaptación con red limitada

Se compararon los dos métodos en Linux con libmpv 0.40 y salida virtual de audio y video. La prueba `episode_hls_native_test.dart` generó dos variantes H.264 con AAC de 180p y 90p a 24 fps, con tasas anunciadas de 1,4 Mb/s y 340 kb/s. Tras nueve fragmentos iniciales de un segundo en alta calidad, el servidor HTTP local limitó las descargas a unos 640 kb/s. La prueba retiró ese límite después de dos segundos de avance en 90p.

| Mayor intervalo entre avances de posición | Ejecución 1 | Ejecución 2 | Ejecución 3 |
| --- | ---: | ---: | ---: |
| Cambio de pistas nativo | 2170 ms | 2131 ms | 2091 ms |
| Cambio en los siguientes fragmentos | 84 ms | 83 ms | 94 ms |

Con el búfer conservado, el video pasó de 180p a 90p y regresó a 180p sin saltar ni repetir solicitudes de fragmentos. En la segunda ejecución, la nueva resolución apareció aproximadamente a los 11 s y a los 56 s. Una repetición adicional con este método registró un intervalo máximo de 101 ms. El desfase de audio y video medido en las cuatro ejecuciones fue inferior a 4 ms.

El intervalo se calcula entre eventos de `player.stream.position` que indican avance. La prueba exige un intervalo inferior a 500 ms y un desfase de audio y video inferior a 200 ms. La cadencia de cuadros en una pantalla física y el rendimiento de servidores externos requieren mediciones independientes.

## Repetir las pruebas

Usa el SDK fijado en el repositorio, FFmpeg con libx264 y libmpv. Si la biblioteca está fuera de la ruta estándar, define `ERI_TEST_LIBMPV` con su ruta absoluta.

```sh
flutter pub get --enforce-lockfile
ERI_NATIVE_OFFLINE_TEST=1 flutter test --no-pub --reporter expanded --concurrency=1 \
  test/episode_stream_policy_test.dart test/episode_render_mode_test.dart \
  test/episode_player_initialization_test.dart test/episode_media_info_test.dart \
  test/hls_segment_session_test.dart test/episode_hls_adaptation_test.dart \
  test/episode_hls_native_test.dart \
  test/episode_stream_native_test.dart test/episode_hd_native_test.dart
```

La prueba de HLS genera dos variantes H.264 con audio AAC, limita las transferencias en un servidor HTTP local y recupera la velocidad cuando el video avanza en la variante ligera. Verifica el audio, la recuperación de la resolución superior, la continuidad de la posición, el número de aperturas de la lista maestra y la reproducción posterior de un archivo con una sola pista.

Con FFmpeg compilado con libx265 o libaom, la prueba de fMP4 genera listas mixtas con variantes HEVC o AV1, una alternativa H.264 y fragmentos fMP4 de dos segundos. Inyecta una caída de velocidad para verificar con libmpv la selección de programa, el audio y el avance de video.

En un equipo con GPU, abre el mismo episodio de 1080p en Automático y en Software. Reinicia el reproductor al cambiar de modo. Comprueba el decodificador real, la sincronización, los descartes y los subtítulos tras una pausa, un salto y un cambio de calidad. Compara CPU, GPU y RAM durante el mismo tramo. En Linux, el [procedimiento de cadencia](pruebas/cadencia-60fps/README.md) permite comprobar los cuadros visibles. Queda pendiente repetir esta validación física en Linux y Windows.
