# Reproducción de episodios en escritorio

El menú de calidad muestra el decodificador que usa mpv, el tiempo de arranque, los segundos de video almacenados y los descartes de decodificación y salida. Una propiedad ausente se omite. El valor de inicio mide desde la llamada al reproductor hasta que hay dimensiones de video y avance de posición. Excluye la extracción del enlace, la comprobación del host y la presentación de la textura en el monitor. Los cambios de calidad y los episodios segmentados se muestran sin esa medición.

En los modos de calidad y ahorro de datos, Eri comprueba la conexión al servidor mientras consulta las variantes HLS. La comprobación solo se reutiliza al abrir la primera dirección si coinciden el protocolo, el servidor y el puerto. Cuando el audio va por separado o el episodio usa un recorte, la consulta de variantes se aplaza hasta que el reproductor abre el video.

## Calidad automática en HLS

En el reproductor nativo, **Auto (HLS)** mantiene abierta la lista maestra y muestra la resolución que se está decodificando. Al elegir una calidad fija se detiene el ajuste. Puedes volver a **Auto (HLS)** desde el mismo menú. Los perfiles Calidad y Ahorro de datos conservan su elección inicial si abren una variante fija.

Eri usa la velocidad de entrada, el tiempo de video disponible y la velocidad de reproducción. Por ejemplo, a 2×, diez segundos de video cubren cinco segundos de reproducción. Se aprovechan las lecturas del reproductor sin descargar segmentos de prueba.

- Con menos de seis segundos de reserva, dos muestras de suministro insuficiente pueden activar una bajada. Eri busca la mejor variante inferior que quepa en el 80 % de la capacidad estimada. Si la reproducción ya está detenida por falta de datos y se desconoce la velocidad, elige la más ligera.
- Para subir un nivel, Eri espera al menos doce muestras activas y exige una reserva de seis segundos. Busca un 30 % de margen en tres mediciones de transferencia o en dos recargas rápidas del búfer. Un búfer lleno puede dejar la transferencia a cero. Mientras haya una calidad superior, se conserva la precarga normal en redes rápidas para poder medir las recargas.
- El perfil Estabilidad empieza a reducir la calidad con menos de ocho segundos de reserva y conserva un margen del 30 % al bajar. Para subir exige veinte muestras activas y un 60 % de margen.
- Eri cambia juntas las pistas de video y audio de la variante. Si el motor rechaza el cambio o la posición deja de avanzar durante tres comprobaciones, intenta restaurar las pistas anteriores y suspende los cambios automáticos para esa reproducción. La recuperación de servidores sigue disponible.

Se requiere un episodio con duración conocida y dos o más variantes independientes del mismo origen, con tasas máximas distintas y pistas compatibles identificables en mpv. Las listas con grupos externos, las pistas elegidas manualmente, los recortes, las salas compartidas, DLNA y los reproductores web conservan su gestión habitual. El cambio puede requerir recargar datos. Si el servidor deja de responder o la conexión cae por debajo de la calidad mínima, todavía puede haber pausas.

## Cómo se ajusta la precarga

En Linux y Windows se reutiliza el reloj de reproducción. Cada segundo activo se compara la entrada en bytes por segundo con la suma de las tasas de video y audio, ajustada a la velocidad elegida. La lectura se detiene en pausa, al cerrar o durante un cambio de fuente. El modo web y DLNA conservan su propia gestión.

| Modo | Precarga normal | Red rápida | Red inestable | Retroceso |
| --- | --- | --- | --- | --- |
| Automático, favorito o manual | 32 MiB y 20 s | 20 MiB y 12 s | 48 MiB y 30 s | 6 MiB |
| Ahorro de datos | 12 MiB y 10 s | 8 MiB y 6 s | 12 MiB y 15 s | 3 MiB |
| Estabilidad | 64 MiB y 45 s | 39 MiB y 27 s | 64 MiB y 45 s | 8 MiB |
| Calidad | 64 MiB y 24 s | 39 MiB y 15 s | 64 MiB y 36 s | 12 MiB |

Los límites corresponden a paquetes comprimidos. El uso total de RAM también incluye las superficies del decodificador, el renderizado y la interfaz.

- Dos muestras con una entrada del doble del consumo y al menos cuatro segundos efectivos disponibles reducen la precarga. Después de una interrupción se exigen tres muestras.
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

## Repetir las pruebas

Usa el SDK fijado en el repositorio, FFmpeg con libx264 y libmpv. Si la biblioteca está fuera de la ruta estándar, define `ERI_TEST_LIBMPV` con su ruta absoluta.

```sh
flutter pub get --enforce-lockfile
ERI_NATIVE_OFFLINE_TEST=1 flutter test --no-pub --reporter expanded --concurrency=1 \
  test/episode_stream_policy_test.dart test/episode_render_mode_test.dart \
  test/episode_player_initialization_test.dart test/episode_media_info_test.dart \
  test/episode_hls_adaptation_test.dart test/episode_hls_native_test.dart \
  test/episode_stream_native_test.dart test/episode_hd_native_test.dart
```

La prueba de HLS genera dos variantes H.264 con audio AAC, limita las transferencias en un servidor HTTP local y recupera la velocidad cuando el video avanza en la variante ligera. Verifica el audio, la recuperación de la resolución superior, la continuidad de la posición, el número de aperturas de la lista maestra y la reproducción posterior de un archivo con una sola pista.

En un equipo con GPU, abre el mismo episodio de 1080p en Automático y en Software. Reinicia el reproductor al cambiar de modo. Comprueba el decodificador real, la sincronización, los descartes y los subtítulos tras una pausa, un salto y un cambio de calidad. Compara CPU, GPU y RAM durante el mismo tramo. En Linux, el [procedimiento de cadencia](pruebas/cadencia-60fps/README.md) permite comprobar los cuadros visibles. Queda pendiente repetir esta validación física en Linux y Windows.
