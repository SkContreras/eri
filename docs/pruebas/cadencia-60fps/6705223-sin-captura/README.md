# ERI a 60 fps sin grabación continua

[Paquete reproducible con trazas y scripts](eri-6705223-sin-captura.tar.gz) · [Verificación SHA-256](eri-6705223-sin-captura.tar.gz.sha256)

## Resultado

El raster pasó esperando en el bucle de eventos de Flutter durante **el 56,2 % del tiempo de las esperas largas con Impeller y el 74,6 % con Skia**. Estas cifras salen de una pasada diagnóstica adicional por renderer. En el A/B principal, Skia redujo de 11,42 a 5,57 ms la mediana de lectura del framebuffer y de 35,15 a 33,28 ms la mediana de espera desde el aviso hasta la adquisición. Queda un intervalo mediano de unos dos refrescos de un monitor a 60 Hz.

| Pasada, en orden | Adquisiciones en 10 s | Aviso → adquisición p50 / p95 (ms) | Entre adquisiciones p50 / p95 (ms) | Entre renders p50 / p95 (ms) | Lectura p50 / p95 (ms) |
|---|---:|---:|---:|---:|---:|
| Impeller 1 | 246 | 35,38 / 73,74 | 37,25 / 73,85 | 37,25 / 73,83 | 11,70 / 16,30 |
| Skia 1 | 274 | 33,44 / 68,07 | 33,99 / 68,45 | 33,99 / 68,23 | 5,57 / 9,98 |
| Skia 2 | 277 | 33,11 / 63,87 | 33,51 / 64,27 | 33,54 / 64,23 | 5,16 / 10,07 |
| Impeller 2 | 246 | 35,15 / 76,84 | 37,47 / 81,08 | 37,47 / 81,05 | 11,42 / 17,20 |
| Impeller 3 | 257 | 34,23 / 66,37 | 34,98 / 69,70 | 34,99 / 69,66 | 10,94 / 16,25 |
| Skia 3 | 275 | 33,28 / 65,05 | 34,24 / 65,77 | 34,24 / 65,77 | 6,09 / 10,54 |

Las medianas entre pasadas fueron 246 y 275 adquisiciones por diez segundos. Son operaciones internas. El ensayo carece de una medición independiente de los fotogramas visibles. Para las duraciones de las llamadas GPU/GTK se midió tiempo transcurrido desde CPU, con las posibles esperas que incluye cada llamada.

| Etapa | Impeller, p50 / p95 (ms) | Skia, p50 / p95 (ms) |
|---|---:|---:|
| Llamada de render de mpv | 0,61 / 1,44 | 0,46 / 1,23 |
| Subida de textura GTK | 2,36 / 4,21 | 1,77 / 3,81 |
| Composición GTK | 6,00 / 8,44 | 6,45 / 8,45 |

Las cifras de la segunda tabla son medianas de las estadísticas de cada pasada. La espera se emparejó con el último aviso previo de la misma textura y un máximo de un par por aviso. El tiempo empieza al entrar en la notificación y termina al entrar en la adquisición. La mediana desde cada adquisición hasta el aviso siguiente fue de 0,21–0,25 ms en las seis pasadas. La proximidad indica que el aviso siguiente se observó pronto tras comenzar la adquisición anterior. La traza no asigna un ID de vídeo a ese aviso.

## Dónde se localiza la espera

En cada intervalo aviso→adquisición de más de 16,67 ms, se midió el solapamiento temporal con las llamadas trazadas. La lectura ocupó el 23–27 % del tiempo de espera con Impeller y el 14–16 % con Skia. La unión de todas las llamadas gráficas trazadas en raster y GTK ocupó el 47–52 % y el 37–40 %, respectivamente. Una llamada GTK puede coincidir con una espera del raster. La unión evita el doble conteo y el solapamiento no atribuye causalidad.

En las dos pasadas adicionales se registraron `epoll_wait` y dos variantes de `pthread_cond_wait` del mismo hilo de raster que adquiría la textura. Durante las esperas largas, `epoll_wait` estuvo presente en los 182 intervalos de Impeller y los 242 de Skia. El tiempo de CPU dentro de las llamadas a `epoll_wait` fue del 0,111 % y 0,090 % de su duración. Las dos variantes de espera por condición trazadas no aportaron tiempo a esos intervalos. Los porcentajes de las pasadas adicionales describen llamadas a un sistema operativo. Abarcan el tiempo hasta que la espera retorna y no distinguen la espera del evento de una demora tras quedar listo el hilo. [Bucle del raster de Flutter](https://github.com/flutter/flutter/blob/4d35714800b9266b6693a58e1225ecd7e9e45ed7/engine/src/flutter/fml/platform/linux/message_loop_linux.cc#L44-L70).

[Traza del raster con epoll](linea-temporal-raster.png) · [Traza de las primeras pasadas](linea-temporal.png) · [CSV del A/B](resultados.csv)

## Efecto de grabar la pantalla

Se recontaron siete segundos, del cuarto al undécimo a partir del primer render de mpv, en las trazas actuales y en el paquete publicado. Impeller registró 130–139 adquisiciones con captura y 174–179 sin ella. Skia registró 141–143 con captura y 189–195 sin ella. Las medianas de espera por pasada pasaron de 45,1–48,8 a 34,3–35,2 ms para Impeller y de 45,4–46,4 a 33,2–33,6 ms para Skia. Esta comparación retrospectiva cruza sesiones y la sonda de Skia publicada era un selector cargado al arranque. El resultado es compatible con perturbación del capturador. La magnitud causal exige pasadas intercaladas con y sin grabación en una misma sesión. [Informe y trazas de referencia](https://github.com/SkContreras/eri/tree/6539241d47cdcc0808c5d2b358691c4619d66902/docs/pruebas/cadencia-60fps/55c31b0) · [CSV de la ventana común](ventana-comun.csv).

## Cambio de código que examinaría a continuación

Mantener Skia como mitigación y localizar el despacho desde `Shell::OnPlatformViewMarkTextureFrameAvailable` hasta `Animator::DrawLastLayerTrees` o `BeginFrame`. El motor envía por separado la marca a raster y la solicitud de frame al hilo de interfaz. `Animator::RequestFrame` agrupa solicitudes. En esta ruta Linux, el motor crea el proyecto sin un callback de vsync del host, por lo que entra al temporizador de respaldo a 60 Hz. El plazo solicitado por el motor y el momento real de ejecución en `FlTaskRunner` permitirían distinguir un plazo elegido tarde de una entrega tardía por el bucle GTK. Si se confirma un retraso del despacho GTK, el candidato específico es programar esa fuente con el plazo monotónico absoluto en `fl_task_runner_tasks_did_change_locked`. Si el retraso ya aparece antes de ese plazo, el punto que corresponde revisar es la solicitud y consolidación de frames del animador. [Marca y solicitud](https://github.com/flutter/flutter/blob/4d35714800b9266b6693a58e1225ecd7e9e45ed7/engine/src/flutter/shell/common/shell.cc#L1344-L1376) · [Animador](https://github.com/flutter/flutter/blob/4d35714800b9266b6693a58e1225ecd7e9e45ed7/engine/src/flutter/shell/common/animator.cc#L259-L299) · [Temporizador de vsync](https://github.com/flutter/flutter/blob/4d35714800b9266b6693a58e1225ecd7e9e45ed7/engine/src/flutter/shell/common/vsync_waiter_fallback.cc#L34-L55) · [Despacho GTK](https://github.com/flutter/flutter/blob/4d35714800b9266b6693a58e1225ecd7e9e45ed7/engine/src/flutter/shell/platform/linux/fl_task_runner.cc#L108-L119).

La inspección de código muestra que Flutter pide MSAA para los búferes de trabajo cuando activa Impeller, condicionado a las extensiones GL, mientras que el framebuffer de lectura final de X11 se crea por separado. El A/B cambia de renderer completo. No se consultaron las muestras efectivas por FBO y su contribución queda abierta. No se cambió código de producción, ni se atribuyó la espera a un plazo o a una cola específicos. [Creación del búfer Flutter](https://github.com/flutter/flutter/blob/4d35714800b9266b6693a58e1225ecd7e9e45ed7/engine/src/flutter/shell/platform/linux/fl_engine.cc#L282-L309) · [Framebuffer de lectura X11](https://github.com/flutter/flutter/blob/4d35714800b9266b6693a58e1225ecd7e9e45ed7/engine/src/flutter/shell/platform/linux/fl_opengl_frame.cc#L76-L117).

## Método y reproducción

El bundle coincide en SHA-256 con el release del commit local `6705223cc3055cc9c8926d5871593d1e7fdf915a`, medido para el informe de Skia. Se usó el mismo perfil temporal por protocolo, abriendo el mismo clip sintético por Descargas en un proceso nuevo para cada pasada. Se verificaron ventana flotante XWayland de 1515×798, framebuffer de 1894×998, vídeo de 1517 px de ancho, monitor de 1920×1080 a 60 Hz con escala 1,25, batería y `powersave` antes y después. Ambos renderers usaron EGL aislado, `vaapi-copy`, NV12 y los mismos parámetros de mpv. Las ocho instancias cerraron con código 0 y confirmaron la parada terminal del motor. El arnés permite 15 segundos de cierre.

Tras obtener la imagen de calibración y descartarla, el arnés espera 750 ms y marca un tramo de diez segundos con `CLOCK_MONOTONIC`. Se verifican eventos de todas las etapas antes y después de sus límites y cerca de ambos extremos. Durante el tramo se usa la misma sonda C para los dos renderers. Las dos pasadas de epoll añaden otra sonda C. Los eventos se vuelcan al cerrar. Las figuras muestran los eventos en tiempo relativo a ese comienzo. Las barras de llamadas muy breves tienen un ancho gráfico mínimo de 0,45 ms. El tramo no usa PTS, grabación continua, observación física del monitor ni contadores de tiempo de GPU.

Desde el paquete extraído, con las dependencias del [ensayo publicado](https://github.com/SkContreras/eri/blob/6539241d47cdcc0808c5d2b358691c4619d66902/docs/pruebas/cadencia-60fps/55c31b0/README.md#comandos):

```bash
sha256sum -c SHA256SUMS.txt
bash comandos/recalcular.sh
```

Para repetir la medición, usa una copia del paquete, conserva las pasadas publicadas y crea una carpeta vacía de resultados. El bundle debe incorporar el parche `skia-x11.patch` publicado y compilarse en release sobre `55c31b0`. La ruta de cabeceras es `linux/flutter/ephemeral` del checkout usado para ese build.

```bash
bundle=/ruta/al/bundle-con-6705223
(cd "$bundle" && sha256sum -c /ruta/al/paquete/bundle-6705223.sha256)
bash comandos/preparar-sondas.sh /ruta/checkout/linux/flutter/ephemeral
mv pasadas pasadas-publicadas
mkdir pasadas
bash comandos/lote.sh "$bundle" "$bundle" \
  'sin-cap-impeller-1 eri opciones' 'sin-cap-skia-1 eri skia-opciones-nativo' \
  'sin-cap-skia-2 eri skia-opciones-nativo' 'sin-cap-impeller-2 eri opciones' \
  'sin-cap-impeller-3 eri opciones' 'sin-cap-skia-3 eri skia-opciones-nativo'
bash comandos/lote.sh "$bundle" "$bundle" \
  'perfil-raster-impeller eri raster-impeller' 'perfil-raster-skia eri raster-skia'
bash comandos/recalcular.sh --nuevo
```

Las reejecuciones nuevas actualizan los CSV y JSON derivados con `--nuevo`. Para volver a dibujar las figuras se necesita Matplotlib. El archivo comprimido conserva las trazas por llamada, marcas de inicio y fin, configuración, resultados y scripts. Las únicas imágenes son las líneas temporales generadas.
