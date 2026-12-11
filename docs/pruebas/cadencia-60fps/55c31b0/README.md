# ERI a 60 fps en XWayland

[Paquete reproducible](eri-cadencia-55c31b0.tar.gz) · [Verificación SHA-256](eri-cadencia-55c31b0.tar.gz.sha256)

La copia pública conserva las capturas del clip, las trazas y los scripts. Los metadatos auxiliares del monitor y de las ventanas conservan los campos de geometría y presentación usados para la prueba.

La prueba mantiene el mismo búfer, área de vídeo, decodificador y modo de ventana. El reproductor mínimo mejoró algo respecto a ERI, pero reprodujo el mismo patrón general de cadencia. La captura redujo de forma importante la frecuencia de llamadas de render en ambas aplicaciones.

## ERI frente al reproductor mínimo

| Compilación release, sin sonda | IDs por pasada (de 600) | Mediana de IDs | p95 del intervalo entre IDs, por pasada |
| --- | --- | ---: | --- |
| ERI desde Descargas | 140, 144, 132 | 140 | 104,1 · 104,9 · 119,0 ms |
| Flutter + MediaKit mínimo | 148, 146, 137 | 146 | 105,1 · 99,8 · 104,5 ms |

El mínimo ganó 8, 2 y 5 IDs en las parejas. La diferencia entre medianas fue de 6 IDs. Los rangos se solaparon. Una referencia previa a este piloto, con ERI sin sonda, dio 144/600. Todas estas capturas cubrieron el intervalo completo, con cero muestras ambiguas y cero IDs en retroceso. Los IDs ausentes corresponden a la serie observada por el capturador.

Las dos pasadas trazadas de ERI dieron 117 y 135 IDs y las del mínimo, 141 y 152. La traza puede perturbar la cadencia de ERI. Por eso la comparación principal se hizo sin sonda y se conservan por separado las mediciones instrumentadas. El reloj de captura solo se instrumentó en esas pasadas y registra una única línea en la primera muestra.

## Dónde se empleó el tiempo

| Etapa de ERI con sonda | Mediana por pasada | p95 por pasada |
| --- | --- | --- |
| Notificación de textura | 0,077 · 0,077 ms | 0,222 · 0,173 ms |
| Último aviso hasta adquirir la textura | 47,63 · 47,44 ms | 96,42 · 89,94 ms |
| Render de mpv | 0,75 · 0,78 ms | 1,40 · 1,24 ms |
| Lectura del framebuffer de Flutter | 13,45 · 14,27 ms | 17,77 · 17,68 ms |
| Subida de textura GTK | 2,57 · 2,85 ms | 4,17 · 3,69 ms |
| Composición GTK | 5,56 · 4,82 ms | 9,57 · 6,24 ms |

La llamada individual más costosa en las medianas fue la lectura. En ERI, 14 y 35 lecturas superaron 16,67 ms en esas dos pasadas. La espera observada desde la última notificación hasta la adquisición fue mayor que las llamadas individuales. Es un intervalo de planificación y trabajo pendiente, con posibles notificaciones coalescidas. Se midió en el piloto compartido, sin atribuirlo a una espera de GPU específica.

En las dos trazas de ERI hubo 116 y 134 intervalos entre IDs de al menos 33,3 ms. De esos intervalos, 115 y 131 tuvieron solo la muestra del extremo siguiente. Hubo 10 y 32 intervalos que se solaparon con una lectura que superó 16,67 ms. Esos solapamientos no asignan cada ID faltante a una etapa. En el mínimo, la lectura tuvo mediana de 10,01 y 9,97 ms y ninguna superó 16,67 ms, con 140 y 151 intervalos de al menos 33,3 ms observados. Por tanto, reducir los picos de lectura por sí solo no explica toda la cadencia.

En una ventana de siete segundos del mismo tramo de ejecución, ERI llamó a `mpv_render_context_render` 139 y 133 veces con captura y 220 veces sin ella. El mínimo llamó 147 y 138 veces con captura y 234 sin ella. Son llamadas nativas, sin asignación de IDs visibles. Los registros sin captura confirmaron en ambas aplicaciones `current-vo=libmpv`, `hwdec-current=vaapi-copy`, `hwdec=auto-copy`, `video-sync=audio`, `video-timing-offset=0.05` y NV12. Los logs registraron textura EGL aislada con Mesa Intel ADL-N.

[Resultados por pasada](resultados.csv) · [Contadores](contadores.csv) · [Línea temporal](linea-temporal.png)

## Cambio del renderer de Flutter en XWayland

Las pruebas anteriores señalan trabajo en la ruta compartida de composición y entrega, con una perturbación importante del capturador. Probé una sola variable, el renderer de Flutter. El piloto instrumentado mantuvo la textura EGL y `vaapi-copy`. Skia dio 148 y 148 IDs, frente a 109 en el control intercalado con Impeller. Las medianas de lectura fueron 9,57 y 9,38 ms con Skia, frente a 13,61 ms en ese control.

El cambio en `linux/my_application.cc` permite seleccionar Skia con `SAMEERI_X11_RENDERER=skia`, solo al crear un proyecto Flutter en una pantalla X11. El A/B final usa el mismo binario release y el mismo clip, con la opción ausente o presente. El orden de los pares fue Impeller–Skia, Skia–Impeller, Impeller–Skia. La prueba no carga las sondas.

| Antes y después, mismo release | IDs por pasada (de 600) | Mediana de IDs | p95 del intervalo entre IDs, por pasada |
| --- | --- | ---: | --- |
| Impeller | 114, 103, 122 | 114 | 129,8 · 172,7 · 127,0 ms |
| Skia | 135, 130, 125 | 130 | 110,1 · 111,0 · 107,0 ms |

Skia ganó 21, 27 y 3 IDs en los pares, con un aumento de 16 IDs en la mediana. La mediana del p95 bajó de 129,8 a 110,1 ms. Se conserva como una opción de XWayland porque lo medido es una mejora parcial en este equipo. La frecuencia de 60 fps del clip sigue por encima de lo observado. La causa de los intervalos largos restantes y la cadencia física sin capturador quedan abiertas.

Para reproducir el A/B del release, aplica [el parche](skia-x11.patch) a la revisión de referencia y compila con el script de release. Con `/ruta/candidato` apuntando al bundle resultante:

```bash
bash comandos/lote.sh /ruta/candidato /ruta/control-minimo \
  'nativo-impeller-1 eri control' 'nativo-skia-1 eri skia-nativo' \
  'nativo-skia-2 eri skia-nativo' 'nativo-impeller-2 eri control' \
  'nativo-impeller-3 eri control' 'nativo-skia-3 eri skia-nativo' \
  'nativo-skia-opciones eri skia-opciones-nativo'
python3 comandos/verificar-condiciones.py
bash comandos/probar-candidato.sh /ruta/candidato
```

Para arrancar ese release con la opción activada:

```bash
SAMEERI_X11_RENDERER=skia /ruta/candidato/sameeri
```


## Comprobaciones del cambio

El commit local `6705223cc3055cc9c8926d5871593d1e7fdf915a` contiene la opción. El parche de cierre sigue en la ascendencia y los archivos de parada terminal conservan sus huellas en Git. Las seis pasadas del A/B final terminaron con código 0 y el mensaje de parada del motor antes de regresar de `main`. La pasada de opciones con Skia confirmó `libmpv`, `vaapi-copy`, NV12 y los mismos parámetros de sincronización de la referencia.

Con Skia, la imagen conservó el ID 58 en pausa, avanzó a 108 al reanudar, saltó a 402 con el deslizador y siguió al ID 474 al redimensionar. Se volvió a Descargas y se cerró con código 0. En otra pasada, un clip de prueba con audio produjo un WAV en una salida PulseAudio dedicada con un pico de −18 dBFS. El cierre también dio código 0. Esa pasada verifica la salida de audio y sus cifras quedan fuera del A/B de cadencia. Pasaron las 25 pruebas Flutter seleccionadas y el test nativo `terminal_shutdown_registry` de CTest.

Las capturas de calibración de ventana completa se descartan del paquete. Los registros incluyen las franjas del clip sintético, los PTS, la traza original de CPU, los resúmenes, los registros de compilación y las huellas de los binarios. Dos intentos de calibración del mínimo ajustaron el alto a 854 píxeles de Flutter. Dos arranques de ERI con la primera variante de la sonda dejaron Descargas vacío al heredarse `LD_PRELOAD` en programas auxiliares. La sonda final elimina esa herencia. Esos cuatro intentos quedan fuera de la tabla.

## Referencia y alcance

La base fue [`55c31b0`](https://github.com/SkContreras/eri/commit/55c31b0e14ac0932ce0ce218210de64b2d219708) en `fix/bugs-and-stability`. Contiene el parche de cierre [`4cab81c`](https://github.com/SkContreras/eri/commit/4cab81c423b5d70f7f26ef4f81195fe999d6f69e). Se usaron Flutter 3.50.1, engine `4d35714800`, las dependencias fijadas y los dos parches de `linux/media_kit_software_frames.cmake`. `identidad.txt` verifica las huellas del complemento efectivo y `build.sha256` identifica el bundle de cada pasada. Las huellas del runner, del engine y del complemento son iguales en ERI y el reproductor mínimo. Los AOT de Dart difieren por diseño.

La entrada de ERI fue Descargas, con un perfil desechable y sin una extensión activa para el clip. El reproductor local crea `Player` con protocolos `file` y `data`, abre el archivo pausado y llama a `play()`. El mínimo usa ese mismo arranque, `Video` sin controles y `hwdec=auto-copy`. Reutiliza el runner con el cierre terminal y espera a que MediaKit termine las destrucciones de mpv.

Monitor de 1920×1080 a 60 Hz, escala 1,25, XWayland en Hyprland 0.57.2, Intel Alder Lake-N y Mesa 26.3.1. La política era `powersave` y el equipo estaba en batería. La ventana flotante midió 1515×798 unidades de Hyprland, con un búfer X11 de 1894×998 y un ancho visible de video de 1517 px. La franja medida está dentro del clip y su posición vertical varió con el diseño de cada vista. Todas las pasadas registran dimensiones y modo antes y después. No se usaron los conteos históricos de otra sesión como controles de este ensayo.

## Relojes e instrumentación

`trazar.c` amplía la sonda publicada con eventos de inicio y fin, TID y punteros de contexto o textura cuando están disponibles. Intercepta el aviso de mpv, la marca de Flutter y la adquisición de `TextureGL`, además de render de mpv, lectura del framebuffer, subida y dibujo GTK. El búfer acotado se vuelca al cerrar. La sonda deja intactos los parámetros de render y llama a los mismos callbacks originales. Las consultas de opciones de mpv se activan aparte en pasadas sin capturador. Las capturas tienen 1074×10 px, formato FFV1, PTS variables y los IDs 180 a 779 como tramo de comparación. Cada medición acepta cobertura completa y rechaza ambigüedades y retrocesos.

La traza de la aplicación usa `CLOCK_MONOTONIC`. `reloj-captura.c` registra la primera marca `ready` del protocolo de captura de Wayland y la hora local de recepción. `wf-recorder` 0.6.0 resta esa primera marca a los PTS de vídeo. Se toma esa marca como origen y se conserva la granularidad de 1 ms del Matroska. La diferencia entre timestamp y recepción se registra en `etapas.json`. Es una alineación entre la ejecución y el capturador. El timestamp del compositor y los píxeles capturados tienen límites distintos de una medición física del panel. [Origen de los PTS en wf-recorder](https://github.com/ammen99/wf-recorder/blob/v0.6.0/src/main.cpp#L673-L687).

Las duraciones de lectura, subida, render y dibujo corresponden al tiempo transcurrido en la llamada de CPU. Incluyen posibles esperas. No se midió actividad de GPU por operación, `FrameTiming` de Dart, ni confirmación de presentación física por frame. El intervalo entre última notificación y adquisición se empareja por textura, sin atribuir un ID de video a cada callback. Una ausencia de muestras del capturador deja ese tramo sin observación; no se asigna automáticamente a un descarte de ERI.

## Comandos

Desde un checkout limpio en la revisión exacta y con Flutter 3.50.1 en el PATH:

```bash
bash scripts/build-release.sh
cp -aL build/linux/x64/release/bundle /ruta/control-eri

cp /ruta/datos/comandos/reproductor-minimo.dart lib/cadencia_minimo_temporal.dart
flutter build linux --release --no-pub \
  --dart-define=SAMEERI_YOUTUBE_APP_ID=com.skcontreras.sameeri \
  --target lib/cadencia_minimo_temporal.dart
cp -aL build/linux/x64/release/bundle /ruta/control-minimo
rm lib/cadencia_minimo_temporal.dart
```

Desde el paquete extraído, compila las sondas con el SDK generado por esa build. Los clics están calibrados para el monitor y escala registrados. El lote reserva un espacio de trabajo vacío, verifica foco y geometría y espera hasta 15 segundos al cierre del proceso. Se requieren `hyprctl`, `grim`, `wf-recorder`, FFmpeg, FFprobe, `jq`, XTest y Python 3.

```bash
bash comandos/preparar-sondas.sh /ruta/checkout/linux/flutter/ephemeral

ERI_CADENCE_VIDEO_HEIGHT=854 bash comandos/lote.sh /ruta/control-eri /ruta/control-minimo \
  'eri-1 eri control' 'minimo-1 minimo control' \
  'eri-2 eri control' 'minimo-2 minimo control' \
  'eri-3 eri control' 'minimo-3 minimo control'

ERI_CADENCE_VIDEO_HEIGHT=854 bash comandos/lote.sh /ruta/control-eri /ruta/control-minimo \
  'eri-traza-1 eri traza' 'minimo-traza-1 minimo traza' \
  'eri-traza-2 eri traza' 'minimo-traza-2 minimo traza' \
  'eri-opciones eri opciones' 'minimo-opciones minimo opciones'

bash comandos/recontar.sh
python3 comandos/grafico.py pasadas/eri-traza-1 linea-temporal.png
```

Para recalcular la figura se necesita Matplotlib. El recuento utiliza los archivos FFV1, las calibraciones y los PTS originales. Si vas a repetir capturas, extrae otra copia del paquete para conservar los datos originales.

## Código relevante

- `lib/views/pages/downloads_page.dart`, `_OfflineEpisodePlayerState._start` y `build`, para el arranque, la vista y los controles de Descargas. [Ruta local en 55c31b0](https://github.com/SkContreras/eri/blob/55c31b0e14ac0932ce0ce218210de64b2d219708/lib/views/pages/downloads_page.dart#L886-L1006).
- `lib/services/media/episode_video_controller.dart` y `episode_render_mode.dart` para el modo Hardware, la textura y `auto-copy`. [Selección del controlador](https://github.com/SkContreras/eri/blob/55c31b0e14ac0932ce0ce218210de64b2d219708/lib/services/media/episode_video_controller.dart).
- MediaKit generado en `build/linux/x64/release/media_kit_linux`. `video_output.cc` notifica la textura desde el callback de mpv. `texture_gl.cc` la actualiza en el raster con EGL aislado, `mpv_render_context_render`, `glFlush` y restauración del contexto.
- En el motor Flutter, el aviso de textura se agenda en el raster. La ruta X11 compone su framebuffer, lee con `glReadPixels` y lo sube después en el hilo GTK. [Notificación de textura](https://github.com/flutter/flutter/blob/4d35714800b9266b6693a58e1225ecd7e9e45ed7/engine/src/flutter/shell/common/shell.cc#L1344-L1376) · [Lectura y subida](https://github.com/flutter/flutter/blob/4d35714800b9266b6693a58e1225ecd7e9e45ed7/engine/src/flutter/shell/platform/linux/fl_opengl_frame.cc#L99-L162).
