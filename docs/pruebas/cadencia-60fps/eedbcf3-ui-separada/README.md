# ERI a 60 fps con la UI de Flutter en un hilo separado

[Paquete reproducible con trazas y scripts](eri-ui-separada.tar.gz) · [Verificación SHA-256](eri-ui-separada.tar.gz.sha256) · [Parche experimental](ui-separada.patch)

Separar la UI de Flutter de GTK elevó de **298 a 600** la mediana de adquisiciones de textura en diez segundos. El intervalo mediano entre adquisiciones pasó de **32,99 a 16,68 ms**. El motor, el binario release, Skia, MediaKit, mpv y la geometría fueron los mismos en ambos lados del A/B. La diferencia experimental fue activar la política de hilo UI separado en el arranque.

## Resultados

| Política y número de pasada | Adquisiciones en 10 s | Aviso → adquisición p50 / p95 (ms) | Entre adquisiciones p50 / p95 (ms) | Render de mpv p50 / p95 (ms) | Lectura p50 / p95 (ms) |
| --- | ---: | ---: | ---: | ---: | ---: |
| Compartida 1 | 303 | 32,74 / 48,43 | 32,99 / 48,61 | 0,36 / 0,92 | 7,05 / 9,67 |
| Separada 1 | 600 | 16,51 / 17,17 | 16,68 / 17,28 | 0,72 / 1,38 | 6,55 / 8,62 |
| Separada 2 | 600 | 16,52 / 17,26 | 16,68 / 17,42 | 0,72 / 1,22 | 6,36 / 8,65 |
| Compartida 2 | 298 | 32,87 / 37,85 | 33,11 / 38,05 | 0,35 / 0,72 | 6,69 / 8,86 |
| Compartida 3 | 297 | 32,72 / 58,27 | 32,99 / 58,40 | 0,38 / 0,98 | 7,37 / 11,36 |
| Separada 3 | 601 | 10,21 / 15,02 | 16,66 / 21,49 | 6,42 / 6,80 | 6,49 / 8,92 |

La mediana de la espera aviso→adquisición pasó de 32,74 a 16,51 ms. La mediana de las lecturas de framebuffer cambió de 7,06 a 6,49 ms. En la tercera pasada separada, el render de mpv tomó más tiempo que en las otras dos y la espera antes de adquirir fue menor. Los parámetros de sincronización de mpv coinciden en las seis pasadas. Las duraciones son tiempos transcurridos dentro de las llamadas. Ese desplazamiento de tiempo no identifica por sí solo dónde esperó mpv.

El A/B aporta evidencia de que la política UI compartida con GTK contribuyó al retraso de entrega en esta configuración. El resultado no localiza por sí solo qué callback de GTK o qué plazo del programador originó el retraso. Las 600–601 adquisiciones son operaciones internas. Los seis tramos se midieron sin grabación continua y no se contó la presentación física de fotogramas.

[Comparación de las tres parejas](comparacion-ui.png) · [Línea temporal de la primera pareja](linea-temporal-ui.png) · [CSV completo](resultados-ui.csv).

## Implementación y método

En `linux/my_application.cc` la opción experimental `SAMEERI_X11_UI_THREAD=separate` selecciona `FL_UI_THREAD_POLICY_RUN_ON_SEPARATE_THREAD` antes de crear `FlView`. La condición se basa en el backend X11 real de GDK, que incluye XWayland. La rama separada conserva Skia a través de `SAMEERI_X11_RENDERER=skia`. La política predeterminada y el cierre terminal del motor conservan sus rutas. [API de Flutter](https://github.com/flutter/flutter/blob/4d35714800b9266b6693a58e1225ecd7e9e45ed7/engine/src/flutter/shell/platform/linux/public/flutter_linux/fl_dart_project.h#L132-L155) · [Configuración del ejecutor del motor](https://github.com/flutter/flutter/blob/4d35714800b9266b6693a58e1225ecd7e9e45ed7/engine/src/flutter/shell/platform/linux/fl_engine.cc#L796-L815).

El bundle release del A/B parte del commit local `6705223cc3055cc9c8926d5871593d1e7fdf915a` con el parche `ui-separada.patch`. Usa Flutter 3.50.1. Los binarios del engine y del complemento MediaKit coinciden byte a byte con los del ensayo anterior. Las seis pasadas usan el mismo bundle y la misma sonda. El arnés comprobó `io.flutter.ui` como hilo distinto del principal antes y después de cada tramo de UI separada. Con la política compartida no apareció un hilo dedicado con ese nombre. El orden fue compartida–separada, separada–compartida, compartida–separada.

El clip sintético H.264 a 60 fps se abrió desde Descargas en perfiles nuevos. La ventana XWayland flotante midió 1515×798 lógicos, con framebuffer de 1894×998 y vídeo de 1517 píxeles de ancho. Se verificaron tamaño, monitor y alimentación antes y después. El monitor era de 1920×1080 a 60 Hz, escala 1,25. El equipo usó batería, política `powersave`, GPU Intel ADL-N y Mesa 26.3.1. Los registros confirman EGL aislado y `libmpv` con `vaapi-copy`, NV12, `video-sync=audio` y `video-timing-offset=0,05` en ambas condiciones.

El tramo de 10 segundos empieza después de calibrar el tamaño visible y esperar 750 ms. Se usa `CLOCK_MONOTONIC` y se comprueba cobertura antes y después de los límites. Se cuenta la entrada a `flutter_populate` y se mide el intervalo entre entradas. La espera enlaza cada adquisición con el último aviso previo de la misma textura, con un máximo de un par por aviso. Durante los seis tramos no se inicia `wf-recorder`. Las pruebas de interacción y audio se hacen aparte y quedan fuera de la tabla.

## Reproducir

Para verificar los recuentos y generar la gráfica desde el paquete extraído:

```bash
sha256sum -c SHA256SUMS.txt
bash comandos/recalcular-ui.sh
python3 comandos/grafico-ui.py resultados-ui.csv comparacion-ui.png
```

Para repetir las mediciones con el release experimental, copia o extrae el paquete en un directorio aparte. El paquete incluye el clip, el parche, las sondas y el arnés. Aplica `ui-separada.patch` sobre la revisión local de Skia, o aplica primero `skia-x11.patch` al checkout de `55c31b0` si partes de GitHub. Compila con `bash scripts/build-release.sh` y Flutter 3.50.1. Sustituye las rutas de los siguientes comandos por las de ese checkout y bundle. La prueba usa un espacio vacío de Hyprland y clics calibrados a la geometría registrada.

```bash
bundle=/ruta/al/bundle
bash comandos/preparar-sondas.sh /ruta/checkout/linux/flutter/ephemeral
(cd "$bundle" && sha256sum sameeri lib/{libapp.so,libmedia_kit_video_plugin.so,libflutter_linux_gtk.so}) > bundle.sha256
mv pasadas pasadas-publicadas
mkdir pasadas
bash comandos/lote.sh "$bundle" "$bundle" \
  'ui-compartida-1 eri skia-opciones-nativo' 'ui-separada-1 eri skia-ui-separada' \
  'ui-separada-2 eri skia-ui-separada' 'ui-compartida-2 eri skia-opciones-nativo' \
  'ui-compartida-3 eri skia-opciones-nativo' 'ui-separada-3 eri skia-ui-separada'
bash comandos/recalcular-ui.sh --nuevo
bash comandos/validar-ui-separada.sh "$bundle"
```

La opción del release experimental se activa de esta forma:

```bash
SAMEERI_X11_RENDERER=skia SAMEERI_X11_UI_THREAD=separate /ruta/al/bundle/sameeri
```

## Validación del cambio

La compilación experimental pasó por la pantalla de Descargas, abrió el clip local y verificó pausa, reanudación, salto en el deslizador, redimensionado y regreso a Descargas. La pausa mantuvo el ID 76, la reanudación avanzó al 129, el salto llegó a 400 y el redimensionado continuó hasta 487. En la prueba de audio, un tono sintético produjo −18 dBFS de pico en una salida PulseAudio aislada. Las seis pasadas del A/B y las comprobaciones funcionales cerraron con código 0. El registro confirma la parada terminal del motor antes del retorno de `main`.

La verificación de audio usó un clip con sonido y un capturador de vídeo concurrente. Esa muestra capturó 93 IDs de 600. Pertenece a un protocolo diferente del A/B, y el resultado deja abierta la fluidez en presencia de grabación continua. Las pruebas principales midieron operaciones internas sin capturador.

Los registros de este cambio están incluidos en el paquete. Las capturas de calibración de ventana completa se omiten. En los metadatos de la verificación funcional se conserva la geometría relevante.

El commit local es `eedbcf3376f5d43988a57fbea9a33e3a46095883` en `fix/bugs-and-stability`.

Pasaron las 25 regresiones Flutter seleccionadas y la prueba nativa `terminal_shutdown_registry`.

[Prueba posterior de uso normal con un episodio local](uso-normal/README.md).
