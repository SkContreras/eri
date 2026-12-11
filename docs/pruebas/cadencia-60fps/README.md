# Prueba de cadencia a 60 fps

## Repetir el conteo

Descomprime el paquete y ejecuta `bash recontar.sh` desde esta carpeta. Se requieren Python 3, `ffmpeg` y `ffprobe`. El script lee las dos capturas MKV originales y ejecuta `report.py`, el contador usado durante la prueba. Puedes comparar la salida con `logs/conteo-reproducido.log`.

| Reproductor | Duración de la captura | Registros en el MKV | IDs visibles distintos | Rango de IDs | IDs ausentes |
| --- | ---: | ---: | ---: | --- | ---: |
| mpv nativo, pantalla completa | 7,885 s | 474 | 474 | 116–589 (474 posibles) | 0 |
| ERI release con el prototipo EGL, ventana | 7,858 s | 351 | 202 | 70–540 (471 posibles) | 269 |

## Qué se contó

El clip sintético `cadence-60.mp4` tiene 1.140 fotogramas de video H.264 a 60 fps, resolución de 960 × 540 y una pista AAC silenciosa. Cada fotograma lleva su número de origen en 12 barras claras u oscuras. El capturador `wf-recorder` guardó solamente el recorte de pantalla donde se podían leer esas barras. Los MKV usan FFV1 sin pérdida.

`report.py` decodifica el recorte en escala de grises, toma la mediana de 13 píxeles en el centro de cada barra y descarta una muestra cuando alguno de esos niveles cae fuera de los dos rangos válidos. Una repetición del mismo ID se cuenta una sola vez. En ambas capturas los cambios fueron estrictamente ascendentes. Los denominadores son el último ID menos el primero más uno. El mayor salto fue de un ID en mpv y de 11 en ERI. El límite de 50 IDs del script no excluyó ningún salto de estas dos capturas.

El resultado mide **IDs visibles en las imágenes que entregó el capturador del compositor**. Los 269 IDs ausentes de la captura de ERI no se pueden atribuir a una etapa concreta con estos datos. El registro acumulado de mpv muestra cinco descartes antes de la ventana de captura y se mantiene en cinco durante la muestra.

## Cómo se ejecutó

Ambas pruebas usaron el mismo archivo local y el mismo monitor, a unos 59,96 Hz. Las dos ventanas funcionaron por XWayland dentro de Hyprland. mpv usó pantalla completa y decodificación por CPU. ERI se midió en una ventana y su modo Hardware solicitaba decodificación `auto-copy`. El log de ERI confirma el renderizado OpenGL en la GPU Intel ADL-N. Ese mensaje corresponde al renderizador y no indica qué decodificador aceptó el clip.

### mpv

`capturar-mpv.sh` reproduce la prueba de 60 fps a partir de los argumentos originales y deja el log del reproductor y el del capturador en una carpeta temporal nueva. La geometría predeterminada (`144,425 1190x10`) corresponde al monitor de la prueba. Los registros originales están en `logs/native-x11-60.log` y `logs/native-x11-capture-60.log`. Se usó mpv 0.42.0.

```bash
mpv --no-config --vo=gpu --gpu-context=x11egl --fullscreen --osc=no --osd-level=0 \
  --hwdec=no --script=metrics.lua --start=1 cadence-60.mp4
```

Con mpv activo y tras esperar 0,8 s se capturó el recorte con:

```bash
timeout --signal=INT 8s wf-recorder -y --no-dmabuf -D \
  -g '144,425 1190x10' -c ffv1 -f native-x11-60.mkv
```

### ERI

Se utilizó el ejecutable Linux x86-64 **release** del paquete instalado (el registro de compilación está en `logs/eri-release-build.log`). Se hizo una copia aislada de ese paquete y se sustituyó únicamente `lib/libmedia_kit_video_plugin.so` por el prototipo EGL de MediaKit basado en la propuesta [#1466](https://github.com/media-kit/media-kit/pull/1466). La medición 202/471 corresponde a esa copia y se tomó antes de compilar el commit `bbaab9c`. Los registros originales están en `logs/gpu.log` y `logs/gpu-capture-60.log`.

El clip se abrió en la interfaz normal de ERI desde **Descargas → Cadence test 60 fps → Reproducir**. El perfil temporal contenía el archivo en `documents/jiruhub/episode-downloads/<id>/media/episode.mp4` y un `record.json` marcado como completado. El archivo era idéntico al que abrió mpv. La prueba funcionó con ese archivo local y el reproductor habitual, sin servidor.

Para generar otro perfil temporal con esos dos clips y abrirlo con una copia de la aplicación:

```bash
perfil=$(python3 preparar-perfil-eri.py)
bundle=/ruta/a/una/copia/de/eri-release
GDK_BACKEND=x11 SAMEERI_EPISODE_RENDER_MODE=hardware \
  XDG_CONFIG_HOME="$perfil/config" XDG_DATA_HOME="$perfil/data" \
  XDG_CACHE_HOME="$perfil/cache" XDG_STATE_HOME="$perfil/state" \
  "$bundle/sameeri" > eri-nuevo.log 2>&1
```

`measure.sh` es el script original que pulsó Reproducir, volvió cerca del inicio y capturó los clips de 24 y 60 fps, en ese orden. Se ejecutó en la pantalla de Descargas tras preparar el PID y la geometría de la ventana. `pointer.py` automatiza los clics en XWayland y `window.py` obtiene el ID y tamaño de la ventana. Aquí está el comando de captura equivalente con la región que quedó registrada en la pasada de 60 fps:

```bash
timeout --signal=INT 8s wf-recorder -y --no-dmabuf -D \
  -g '234,440 1064x10' -c ffv1 -f gpu-60.mkv
```

Las coordenadas y los parámetros de lectura de `report.py` dependen del tamaño y la posición del vídeo. Para verificar los números de esta prueba, usa las capturas incluidas con `recontar.sh`.
