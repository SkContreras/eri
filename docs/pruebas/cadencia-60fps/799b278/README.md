# Cadencia de reproducción de ERI a 60 fps

En GitHub están disponibles la [tabla](tabla-resultados.md), los [IDs por pasada](resultados.csv), los [contadores internos de mpv](contadores-mpv.csv) y el [paquete reproducible](cadencia-eri-799b278.tar.gz). Extrae el paquete para usar los comandos de este informe.

La copia pública conserva las capturas válidas del recorte de vídeo, los datos y los registros. Se omitieron las imágenes de ventana completa y el vídeo de la pasada rechazada del deslizador. Los registros de esa pasada se conservaron. Los metadatos del monitor y de la ventana se limitaron a los campos necesarios para entender la configuración, y se ocultaron las rutas personales.

La referencia se compiló con `bash scripts/build-release.sh` desde `fix/bugs-and-stability` en `799b278e14bcad7be7913cc8380352e0ca13e992`. El árbol estaba limpio. El ejecutable es Linux x86-64 release. Su huella y las huellas del complemento, la aplicación AOT y el motor están en `base/sha256.txt`.

## Reproducción

`historico/` recupera los materiales del commit `5fdb8191fe102b399ce17aa71ac737696eb7682e`. El script original reproduce mpv 474/474 y ERI con el prototipo EGL 202/471. El nuevo recuento también verificó que se rechazaron cero muestras en ambos registros históricos. mpv tuvo 0 repeticiones y el prototipo tuvo 149.

Cada condición usa un perfil temporal de Descargas y vuelve al inicio del clip en cada pasada. El clip H.264 de 960×540 se abre con el reproductor habitual de ERI. La región se calibra con una captura de la geometría real. `wf-recorder` registra el recorte FFV1 sin aplicar una frecuencia constante. El rango común es **180–779**, correspondiente a los segundos 3 a 13 del archivo a 60 fps. Se comprueba que la captura cubra ambos extremos y que los IDs sean crecientes. Las muestras inválidas y repetidas se registran por separado. Los archivos `pts.csv` conservan los tiempos originales del capturador y `resumen.json` agrupa los cambios por tiempo de captura y por segundo del clip.

```bash
bash historico/recontar.sh
bash comandos/medir-eri.sh /ruta/al/bundle salida x11 1515x798 3
bash comandos/medir-mpv.sh salida-mpv auto-copy 3
python3 comandos/resumir.py
```

Los comandos de captura están calibrados para Hyprland. Requieren `grim`, `wf-recorder`, `jq`, Python 3, FFmpeg, FFprobe y XTest. Wayland usa el cursor del compositor y `ydotool`. Los clics deben apuntar a una instancia aislada y activa de ERI. En la comparación con mpv se empleó `--vo=gpu --gpu-context=x11egl --hwdec=auto-copy`, con el mismo tamaño de ventana y área de vídeo. El recorte midió 1516 píxeles de ancho de vídeo en mpv y 1517 en ERI debido al redondeo del escalado.

El sondeo `[Cadence]` lee propiedades de libmpv una vez por segundo. La compilación de referencia del sondeo usa el parche de `comandos/instrumentacion-diagnostica.patch`. Los contadores `frame-drop-count` y `decoder-frame-drop-count` describen al reproductor. Los IDs faltantes describen las imágenes entregadas por el capturador.

## Código que participa

- El reproductor local vive en `lib/views/pages/downloads_page.dart`. Usa `createEpisodeVideoController`, que para Linux Hardware solicita textura GL y `auto-copy`. Los controles de Watch quedan fuera de esta ruta.
- CMake aplica el parche de propiedad de buffers software antes del parche EGL. El complemento avisa a Flutter mediante `fl_texture_registrar_mark_texture_frame_available`. Flutter obtiene la textura en su hilo de rasterización. Allí MediaKit cambia al contexto EGL aislado, llama a `mpv_render_context_render`, hace `glFlush` y restaura el contexto de Flutter. El intercambio usa un EGLImage. No se midió una corrupción de buffers en estas pasadas.
- El código efectivo de ERI usa `video-sync=audio` y no suministra `MPV_RENDER_PARAM_BLOCK_FOR_TARGET_TIME`. libmpv usa el valor predeterminado de espera. La referencia de MediaKit 5c533691 sí pasa cero para ese parámetro. El cambio a `video-timing-offset=0` que se ensayó controla la anticipación con la política de audio y se midió por separado. [API de renderizado de mpv 0.42.0](https://github.com/mpv-player/mpv/blob/v0.42.0/include/mpv/render.h#L306) · [MediaKit EGL](https://github.com/freeKC/media-kit/blob/5c533691f0f1d75747b5cdad2456cc09de91ec9b/media_kit_video/linux/texture_gl.cc#L293)
- El motor exacto fue Flutter 4d35714800b9266b6693a58e1225ecd7e9e45ed7. En X11 la implementación de Flutter compone toda la ventana, lee sus píxeles con `glReadPixels` y los sube como una textura para GTK. En Wayland el motor elige subsuperficies. En este monitor el búfer Wayland reportado fue 3030×1596 para una ventana lógica de 1515×798. El XWayland medido usa aproximadamente 1894×998. [Selección del backend](https://github.com/flutter/flutter/blob/4d35714800b9266b6693a58e1225ecd7e9e45ed7/engine/src/flutter/shell/platform/linux/fl_view.cc#L698-L712) · [Lectura y subida en X11](https://github.com/flutter/flutter/blob/4d35714800b9266b6693a58e1225ecd7e9e45ed7/engine/src/flutter/shell/platform/linux/fl_opengl_frame.cc#L99-L162) · [`OnPlatformViewMarkTextureFrameAvailable`](https://github.com/flutter/flutter/blob/4d35714800b9266b6693a58e1225ecd7e9e45ed7/engine/src/flutter/shell/common/shell.cc#L1344-L1376) · [Temporizador de VSync](https://github.com/flutter/flutter/blob/4d35714800b9266b6693a58e1225ecd7e9e45ed7/engine/src/flutter/shell/common/vsync_waiter_fallback.cc#L28-L53)

## Resultados

| Condición | IDs por pasada (de 600) | Mediana de IDs | Repeticiones en el tramo | Inválidas en toda la captura | Mediana de p95 (ms) |
| --- | --- | ---: | --- | --- | ---: |
| ERI release original, XWayland | 263, 270, 259 | 263 | 107, 66, 47 | 0, 0, 0 | 69.0 |
| mpv equivalente, XWayland y VA-API copy | 263, 278, 259 | 263 | 0, 0, 0 | 0, 0, 0 | 59.0 |
| ERI release original, ventana pequeña | 357, 328, 349 | 349 | 12, 21, 0 | 0, 0, 0 | 49.0 |
| ERI release original, Wayland | 121, 116, 125 | 121 | 4, 2, 2 | 0, 0, 0 | 146.3 |
| ERI con sonda, referencia XWayland | 239, 232, 218 | 232 | 3, 4, 5 | 0, 0, 0 | 79.5 |
| Sonda con CPU y textura EGL | 226, 214, 203 | 214 | 1, 0, 2 | 0, 0, 0 | 78.6 |
| Sonda con deslizador estático | 151, 167, 134 | 151 | 0, 0, 0 | 0, 0, 0 | 108.6 |
| Sonda con video-timing-offset=0 | 186, 184, 194 | 186 | 6, 1, 0 | 0, 0, 0 | 94.4 |
| Prototipo de ventana X11 directa | 153, 139, 141 | 141 | 0, 0, 1 | 0, 0, 0 | 107.2 |
| Sonda nativa, espera de mpv predeterminada | 138, 137, 137 | 137 | 2, 3, 3 | 0, 0, 0 | 109.4 |
| Sonda nativa, BLOCK_FOR_TARGET_TIME=0 | 129, 136, 127 | 129 | 5, 5, 2 | 0, 0, 0 | 125.8 |

La condición estrecha de XWayland tuvo una mediana de 349 IDs frente a 263 en la referencia ancha. Se solicitaron 1050×600, pero Hyprland registró 1050×807 y una ventana no flotante en las tres pasadas. La referencia ancha midió 1515×798 y era flotante. La mediana del p95 de los intervalos bajó de 69 a 49 ms. En la condición estrecha todavía faltaron 243–272 IDs de 600. El resultado combina el ancho con el modo de ventana. [Comparación posterior con ambas ventanas flotantes](geometria-flotante/README.md).

Wayland mantuvo la misma geometría exterior lógica. La imagen visible tuvo 1453 píxeles de ancho debido a la escala interna distinta, frente a 1517 en XWayland. El sondeo adicional confirmó `vaapi-copy` también en Wayland. La muestra de Wayland no demuestra que ese backend sea más lento con otras escalas, motores o controladores.

### Efecto del capturador y del renderizado

- Al igualar las condiciones de la ventana, mpv tuvo una mediana de 263 IDs, la misma que ERI. La comparación histórica 474/474 corresponde a otra configuración, a pantalla completa y con decodificación por CPU.
- Los contadores internos de salida de mpv bajaron de 250–279 descartes a 82–92 en unos nueve segundos cuando se retiró la captura. En ERI con la misma sonda fueron 287–294 con captura y 287–294 sin captura. El contador de descartes del decodificador permaneció en cero. Los resultados sin captura contienen contadores internos y no son un recuento de fotogramas visibles.
- En la referencia de la sonda nativa para X11, la lectura del búfer de Flutter tardó en promedio 13,3 ms por llamada, con picos de 26,5 ms. La subida tardó en promedio 3,0 ms y el render de mpv, 0,93 ms. Las etapas pueden solaparse y sus medias no se suman como si fueran siempre secuenciales. Una sola lectura de 26,5 ms ya excede los 16,7 ms disponibles a 60 Hz. El registro agrupa llamadas con tiempos monotónicos y confirma que la entrega al compositor GTK tiene un coste importante. La sonda también midió el aviso de mpv y la notificación a Flutter, por debajo de 0,2 ms por llamada de media. El número de fotogramas ausentes por etapa no se puede deducir de esos promedios.
- Desactivar `BLOCK_FOR_TARGET_TIME` redujo la mediana de 137 a 129 IDs respecto de la referencia que usaba la misma sonda nativa. Fijar `video-timing-offset=0` también empeoró frente a la referencia instrumentada separada. Se conservaron sus resultados y se retiraron ambos cambios.
- El prototipo con una ventana X11 hija usó `current-vo=gpu` directamente para el vídeo. Sus tres pasadas válidas partieron de procesos nuevos porque la primera reproducción terminó con `BadWindow` al cerrar. El prototipo empeoró la cadencia y se retiró. El primer intento, en el que aún faltaba habilitar la pista de vídeo, se conserva por separado y no forma parte del recuento.
- La primera captura del deslizador estático contenía muestras ambiguas y un retroceso a ID 0. También falló al cerrar. Esa pasada se rechazó y se repitió la condición tres veces. Las tres repeticiones tuvieron cobertura e IDs crecientes. Interrumpir las actualizaciones del deslizador no recuperó fotogramas.

### Qué código corresponde a cada prueba

`base/`, `ventana-pequena-sin-instrumentar/` y `wayland-sin-instrumentar/` usan el artefacto release de 799b278. El cambio de tamaño o backend se realiza en `comandos/medir-eri.sh` sin modificar ERI. Los ficheros `build.sha256`, `ventana.json` y `bibliotecas.txt` permiten verificar el binario, la geometría y las bibliotecas cargadas.

`comandos/instrumentacion-diagnostica.patch` contiene las opciones temporales para las siguientes comparaciones sobre la misma compilación. La versión sin capturador aplica las mismas opciones de la referencia y activa solo `SAMEERI_CADENCE_NO_CAPTURE=1`.

```bash
SAMEERI_CADENCE_METRICS=1 bash comandos/medir-eri.sh /ruta/eri-instrumentado referencia x11 1515x798 3
SAMEERI_CADENCE_METRICS=1 SAMEERI_CADENCE_HWDEC=no bash comandos/medir-eri.sh /ruta/eri-instrumentado cpu x11 1515x798 3
SAMEERI_CADENCE_METRICS=1 SAMEERI_CADENCE_STATIC_CONTROLS=1 bash comandos/medir-eri.sh /ruta/eri-instrumentado slider x11 1515x798 3
SAMEERI_CADENCE_METRICS=1 SAMEERI_CADENCE_OFFSET=0 bash comandos/medir-eri.sh /ruta/eri-instrumentado tempo x11 1515x798 3
SAMEERI_CADENCE_NO_CAPTURE=1 bash comandos/medir-mpv.sh salida-mpv-sin-grabacion auto-copy 3
```

`comandos/prototipo-superficie-x11.patch` es el parche completo de la compilación del prototipo. Se activa solo con `SAMEERI_CADENCE_NATIVE=1` y registra la misma muestra de propiedades al activar `SAMEERI_CADENCE_METRICS=1`. La compilación final de trabajo se restauró a 799b278 tras retirar los ensayos.

```bash
cc -O2 -std=gnu11 -fPIC -shared comandos/perfil-nativo.c -ldl -pthread -o /tmp/eri-cadence-perfil-nativo.so
SAMEERI_CADENCE_METRICS=1 SAMEERI_CADENCE_PRELOAD=/tmp/eri-cadence-perfil-nativo.so bash comandos/medir-eri.sh /ruta/eri-instrumentado perfil x11 1515x798 3
SAMEERI_CADENCE_METRICS=1 SAMEERI_CADENCE_PRELOAD=/tmp/eri-cadence-perfil-nativo.so SAMEERI_CADENCE_NO_BLOCK=1 bash comandos/medir-eri.sh /ruta/eri-instrumentado sin-espera x11 1515x798 3
```

El modo sin espera modifica el parámetro de libmpv en la llamada de renderizado mediante la sonda temporal. El valor de `video-timing-offset` sigue siendo el de la referencia y se registra por separado.

## Comprobaciones del reproductor

- En el release original desde Descargas, el ID quedó fijo en **52** durante la pausa. Al reanudar avanzó a **105**. Un salto mediante el deslizador avanzó a **397** y el cambio de tamaño continuó la reproducción hasta **478**. El regreso a Descargas y el cierre normal de la instancia devolvieron código **0**. Los registros están en `validar-controles/`.
- Las métricas de libmpv conservaron audio como reloj de sincronización. El ensayo de `video-timing-offset=0` mostró una mediana del valor absoluto interno de A/V de 3,2–14,3 ms, frente a 0,007–0,011 ms en la referencia instrumentada. Estas cifras describen los relojes internos de libmpv. La captura multiplexada no entregó muestras de audio en este entorno. Se comprobó por separado el sonido real con pulsos, un monitor de audio temporal y FFmpeg. `validar-audio-separado/` conserva el WAV de unos 12 s, libre de otra fuente del sistema, con un pico de −14,8 dB. También conserva la captura de vídeo de la misma reproducción. Los dos capturadores independientes no se usaron para calcular un desfase físico preciso.
- Pasaron **55 pruebas Flutter** de selección del modo de renderizado, aislamiento, inicialización y descargas. El primer intento se interrumpió por la cuota de `/tmp`. La repetición con un directorio temporal en `/dev/shm` terminó correctamente. Se conservan ambos logs.
- `git-final.txt` registra el árbol limpio de `fix/bugs-and-stability` en `799b278`. La verificación SHA-256 confirmó que la compilación restaurada coincide con la referencia.

La mejora medida se limita a reducir el tamaño de la ventana. La cadencia de 60 fps en una ventana grande sigue pendiente. El coste de composición de Flutter en X11 y el efecto de la captura quedaron medidos por separado. La decodificación, el deslizador, el ajuste de anticipación y el render directo ensayados no dieron una corrección suficientemente estable para conservar en la aplicación.
