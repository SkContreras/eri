# Reproducción de episodios con alto consumo de CPU en Windows

En Sameeri 0.1.17 (`1c24e56`) aparecían franjas negras sobre la parte inferior del vídeo y tirones al reproducir distintos episodios. Elegir **Software** quitó las franjas en el equipo afectado, pero el consumo de CPU siguió alto. La opción cambia cómo se procesa el vídeo. Flutter decide por separado cómo dibujar la ventana.

## Qué encontramos

Direct3D podía crear un dispositivo aunque Windows estuviera emulando la GPU con WARP, su renderizador por software. En esa situación, el procesador también ejecutaba el trabajo gráfico de Impeller al presentar cada fotograma. El fondo animado de la biblioteca seguía detrás de la página de episodios y un degradado quedaba totalmente cubierto en pantalla completa.

Para aislar el coste de la interfaz mantuvimos la decodificación por CPU y cambiamos el motor gráfico en una copia de diagnóstico. Con la página completa y WARP, las dos muestras con Impeller dieron 80,30 % y 82,55 % de CPU. Con Skia dieron 21,16 % y 25,23 %. Estas muestras exploratorias duraron cinco segundos y se distinguen de la comparación final del parche.

## Qué hace el parche

- Al arrancar, [el ejecutable de Windows](../../../windows/runner/main.cpp) consulta [el adaptador que devuelve Direct3D](../../../windows/runner/utils.cpp). Reconoce tanto la marca de adaptador por software como el identificador de Microsoft Basic Render Driver (`1414:008c`), incluso cuando falta esa marca. Guarda el resultado y libera el dispositivo de prueba.
- Si no puede confirmar un adaptador físico, Eri inicia Flutter con Skia y el [modo Automático](../../../lib/services/media/episode_render_mode.dart) usa vídeo por CPU. Con un adaptador físico conserva el motor predeterminado y solicita decodificación acelerada cuando está disponible. Las opciones manuales Hardware y Software siguen controlando el vídeo. Para detectar un cambio de adaptador hay que reiniciar Eri.
- [El fondo de navegación](../../../lib/router/router.dart) queda dentro de la pantalla que lo utiliza. Flutter puede dejar de dibujarlo cuando una página opaca la cubre. [El reproductor](../../../lib/views/pages/watch/video/episode_watch_page.dart) omite el degradado en pantalla completa y lo recupera al volver a la ventana sin recrear el vídeo.

El parche conserva la selección de calidad, la resolución y la frecuencia de fotogramas de la fuente.

## Mediciones del 16 de diciembre de 2026

Equipo con Windows, Intel Xeon E5-1603 de cuatro hilos, Radeon RX 560 y Flutter 3.50.1. Los porcentajes representan la parte de la capacidad total de CPU que utilizó el proceso de prueba.

| Adaptador y versión | Vista | Muestra 1 | Muestra 2 | Media |
|---|---|---:|---:|---:|
| WARP · original en Software | Ventana | 80,59 % | 78,88 % | 79,74 % |
| WARP · parche en Automático | Ventana | 38,92 % | 34,50 % | 36,71 % |
| WARP · original en Software | Pantalla completa | 82,49 % | 80,62 % | 81,56 % |
| WARP · parche en Automático | Pantalla completa | 21,81 % | 18,94 % | 20,38 % |
| Radeon · parche en Automático | Ventana | 9,18 % | 10,02 % | 9,60 % |
| Radeon · parche en Automático | Pantalla completa | 3,84 % | — | 3,84 % |

En las dos variantes con WARP, mpv confirmó decodificación por CPU (`decoder=no`). Con la Radeon, mpv informó `d3d11va-copy` y Windows registró actividad de decodificación de vídeo para ese proceso. No se midió una referencia anterior con Radeon en esta serie.

### Método y límites

Usamos ejecutables de diagnóstico con el arranque nativo de Windows, el reproductor de Eri, sus controles y una lista de 28 episodios. El clip local de 15 segundos era H.264 de 1280 × 720 a 24 fps, con la salida de audio desactivada. WARP se aplicó solo a los ejecutables de prueba. La superficie se mantuvo en 1264 × 681 píxeles. En pantalla completa el reproductor ocupó toda esa superficie.

En cada pasada volvimos al segundo 1 del clip, esperamos 3,6 segundos y medimos durante 6 segundos. Calculamos el porcentaje como `100 × incremento del tiempo de CPU del proceso / (tiempo transcurrido × hilos lógicos)`. Las muestras son breves y corresponden a un solo equipo.

El [registro original](mediciones.txt) contiene cinco ejecuciones, en orden. Las primeras dos aíslan Skia e Impeller. En ellas, `xn` incluye el fondo de navegación, `x` lo excluye, `xf` activa pantalla completa, `xfg` omite además el degradado y `justVideo` muestra solo el vídeo. Las últimas tres corresponden al parche en WARP, la referencia en WARP y el parche con Radeon. `advanced` es el avance en milisegundos, `frames` cuenta llamadas de Flutter en Dart y `drops` refleja el contador de descartes de mpv. Las actualizaciones de textura nativa pueden ocurrir sin llamadas en Dart. El contador de descartes por sí solo no mide la fluidez percibida.

## Cómo verificar el paquete de Windows

1. Compilar el [ejecutable completo](../../../README.md) con `powershell -NoProfile -File scripts/build-windows.ps1`. El cambio afecta tanto al arranque nativo como al código Dart.
2. Elegir **Automático**, reiniciar Eri y reproducir el mismo tramo con la misma fuente, resolución y tamaño de ventana. Repetir en un entorno con renderizado por software y en otro con aceleración disponible. Elegir Software en una PC con GPU cambia el vídeo, pero deja la interfaz acelerada.
3. Revisar en el registro de Eri la línea `[EpisodeProbe]` y sus campos `windowsPhysicalAdapter`, `render` y `hwdec`. Para confirmar el uso real de la GPU, comprobar también la actividad de decodificación del proceso en Windows. Una solicitud de aceleración puede terminar en decodificación por CPU según el códec.
4. Alternar entre ventana y pantalla completa, mostrar y ocultar los controles, adelantar y cambiar de episodio. Verificar que el vídeo conserve su posición al cambiar de vista y que el fondo vuelva al salir.

Pasaron 38 pruebas automatizadas, incluidas las de [selección del modo](../../../test/episode_render_mode_test.dart), [pantalla completa](../../../test/episode_watch_page_test.dart) y [reproducción MP4 y HLS](../../../test/episode_stream_native_test.dart). Queda por probar el instalador completo y reproducir durante más tiempo el episodio original en línea para verificar las franjas y los tirones.
