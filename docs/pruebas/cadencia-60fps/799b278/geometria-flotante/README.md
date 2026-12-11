# Cadencia con ventanas flotantes

En XWayland, reducir el ancho de 1515 a 1050 mantuvo la altura en 798 y elevó la mediana de 161 a 175 IDs distintos sobre 600. El aumento fue de 14 IDs, un 8,7 %. Los rangos se solaparon. Esto muestra una mejora modesta al reducir el ancho en esta sesión. El efecto del modo de ventana por separado sigue pendiente de una comparación a igual tamaño.

## Resultados

| Condición | Ventana lógica | Búfer de render | Ventana en pantalla | Ancho del vídeo en pantalla | IDs de 600 por pasada | Mediana | Mediana del p95 entre IDs |
| --- | --- | --- | --- | ---: | --- | ---: | ---: |
| XWayland ancha | 1515×798 | 1894×998 | 1893×997 | 1517 px | 161, 145, 167 | 161 | 95,5 ms |
| XWayland estrecha | 1050×798 | 1313×998 | 1312×997 | 1312 px | 179, 175, 164 | 175 | 87,1 ms |
| Wayland con búfer igualado | 947×499 | 1894×998 | 1183×623 | 788 px | 151, 133, 142 | 142 | 105,0 ms |

Todas las ventanas estaban flotantes y fuera de pantalla completa. La altura medida en pantalla fue idéntica en las dos condiciones de XWayland. Wayland igualó el búfer de XWayland ancho, con una ventana y un área visible de vídeo menores. La mediana de Wayland quedó en 142. En esta comparación también cambian el escalado final y el tamaño visible, por lo que las cifras corresponden a la configuración completa de cada backend.

La prueba anterior dio 263 y 349 IDs con geometrías y modos de ventana mezclados. Aquí se comparan las tres condiciones dentro de la nueva sesión, con el mismo recorte de captura. En la segunda pasada ancha, ERI registró una falla de segmentación al cerrar. La captura ya había terminado con la ventana verificada y cubrió todo el tramo. Se conserva la pasada y su código de salida `139`.

[Descargar resultados por pasada](resultados.csv) · [Descargar capturas y scripts](geometria-flotante.tar.gz) · [Comparar con el informe anterior](../README.md)

## Método

Se usó el release Linux x86-64 de ERI en [`799b278`](https://github.com/SkContreras/eri/commit/799b278e14bcad7be7913cc8380352e0ca13e992), con las mismas huellas del [informe anterior](../README.md). Cada pasada inicia un proceso y un perfil de Descargas nuevos en un espacio de trabajo vacío. Reproduce el clip sintético H.264 de 960×540 a 60 fps en el reproductor habitual. Las pruebas de cadencia usan textura EGL y los parámetros de mpv del release. Las trazas de tamaños se hicieron en procesos separados. En XWayland, el tamaño de la ventana X11 coincidió con el de la última lectura de Flutter mediante `glReadPixels`. En Wayland se registró la creación y entrega del búfer de 1894×998 a la subsuperficie. El primer intento de la sonda X11 falló durante el arranque. Se repitió con el punto de entrada de OpenGL y se verificaron ambos tamaños.

Se centró cada ventana y se verificaron tamaño y estado antes y después de cada pasada. `grim` midió los píxeles que ocupa la ventana en pantalla. El monitor de 1920×1080 se mantuvo a 60 Hz y escala 1,25. Hyprland 0.57.2 tenía `xwayland:force_zero_scaling=true`. La GPU era Intel ADL-N con Mesa 26.3.1. La alimentación y la política de CPU del equipo se mantuvieron, con corriente y `powersave`.

`wf-recorder` 0.6.0 capturó una franja de 860×8 unidades lógicas, 1074×10 píxeles efectivos, con FFV1 y PTS variables. Se contaron IDs distintos del tramo 180–779. Los IDs corresponden a las imágenes entregadas por el capturador. Se exigió cobertura del tramo, cero retrocesos y cero muestras ambiguas. Las capturas se alternaron en este orden, distribuido en dos tandas.

1. XWayland ancha, XWayland estrecha y Wayland.
2. XWayland estrecha, Wayland, XWayland ancha, XWayland ancha, Wayland y XWayland estrecha.

## Reproducción

Extrae el paquete y ejecuta el recuento con Python 3, FFmpeg y FFprobe.

```bash
sha256sum -c geometria-flotante.tar.gz.sha256
mkdir geometria-flotante
tar -xzf geometria-flotante.tar.gz -C geometria-flotante
cd geometria-flotante
bash comandos/recontar-geometria.sh
```

Para medir de nuevo, ejecuta los comandos desde un espacio de trabajo vacío de Hyprland y con el mismo bundle release. Se requieren `jq`, `grim`, `wf-recorder`, XTest y, para Wayland, `ydotool` con su servicio activo. Los clics están calibrados para la escala de este monitor y el perfil aislado.

```bash
bundle=/ruta/al/bundle
bash comandos/medir-geometria.sh "$bundle" nueva/x11-ancha x11 1515x798
bash comandos/medir-geometria.sh "$bundle" nueva/x11-estrecha x11 1050x798
bash comandos/medir-geometria.sh "$bundle" nueva/wayland wayland 947x499
bash comandos/medir-geometria.sh "$bundle" nueva/wayland-traza wayland 947x499 traza
```

El paquete guarda las franjas del clip sintético, registros, PTS, geometrías, scripts y los extractos de las trazas de XWayland y Wayland. Las imágenes de calibración se descartan tras extraer sus medidas.

Para verificar el búfer de Flutter en XWayland, compila la sonda de geometría y úsala en una pasada separada.

```bash
cc -std=c11 -Wall -Wextra -Werror -shared -fPIC -o /tmp/leer-tamano-gl.so comandos/leer-tamano-gl.c -ldl
ERI_CADENCE_GL_PROBE=/tmp/leer-tamano-gl.so \
  bash comandos/medir-geometria.sh "$bundle" nueva/x11-traza x11 1050x798 traza
rg 'Búfer GL' nueva/x11-traza/eri.log
```
