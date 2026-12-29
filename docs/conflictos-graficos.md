# Gráficos de vídeo antes del lanzamiento

La revisión parte del [PR 72](https://github.com/SkContreras/eri/pull/72) en [d5c4c31](https://github.com/SkContreras/eri/commit/d5c4c311903ac72fc3046f09f4e731eefc5c0b96). La corrección incluye la [transferencia de fotogramas de CPU de c20805f](https://github.com/SkContreras/eri/commit/c20805fd7abbb70f3183c122b0f538a72cba0438). El trabajo se mantiene en una rama independiente para revisar los cambios antes de integrarlos.

| ID | Resultado de la revisión | Prueba de regresión |
| --- | --- | --- |
| 01 | Flutter puede devolver el descriptor después de fallar la importación. La salida anterior sigue activa durante la [lectura de prueba y el primer fotograma real](windows-video-memory.md#sustitución-de-una-textura). | Rechazo tras devolver el descriptor, respuesta durante el cierre, primer fotograma fallido, cambio rápido de tamaño, cierre con respuesta pendiente y recuperación por píxeles. |
| 02 | Un aplazamiento por memoria podía prolongar la espera indefinidamente. El [plazo de Anime4K](anime4k.md) se mantiene en ocho segundos. Una imagen fija con audio en movimiento también activa la recuperación. | Temporizador sin sondeos, ventana en movimiento, presupuesto agotado incluso con imagen activa, pausa, carga, saltos y sustitución de la textura. |
| 03 | La omisión de la GPU estaba en la [biblioteca de demostración](../lib/store/player.dart). La [edición actual de Store](microsoft-store.md) ya usaba el controlador de escritorio. | Adaptador presente, ausente o de software, error de plataforma y verificación de archivos en el proyecto aislado. |
| 04 | `hwdec-current` identifica la decodificación. El [estado de la textura](../lib/services/media/video_output_status.dart) comprueba además el renderizador que usa mpv en Windows y Linux. | Decodificador acelerado con salida por CPU, cambio de renderizador en reproducción, llvmpipe, identificador reutilizado y copia D3D de fotogramas de CPU. |

## Comprobaciones de esta rama

- El análisis de los 12 archivos Dart modificados dio cero errores, cero advertencias y siete observaciones informativas.
- En 27 archivos de pruebas de reproducción, recursos, Windows y Store pasaron 225 casos. Siete requieren integraciones o una plataforma específica. Pasaron también las 24 pruebas Python de empaquetado.
- En la preparación actual de Store se ejecutaron 40 casos con éxito. Se omitieron 12 que usan puertos locales. La prueba de QuickJS se ejecutó con la biblioteca local de Isar, sin incorporarla al paquete. Los recuentos de Store corresponden a su configuración específica.
- Se generaron los paquetes de recursos y el núcleo Dart de depuración en Linux para ambas configuraciones. Continúan los avisos de la dependencia `file_picker`. Se usó Flutter 3.50.1 disponible localmente. El proyecto fija 3.50.4.
- CMake aplicó dos veces los parches sobre copias limpias del complemento. El [ensayo nativo](../tools/video_output/check.py) compiló la biblioteca Linux y verificó el símbolo exportado. En una ráfaga sintética de 500 avisos antes de dar paso a GTK, la cola de software pasó de 500 renderizados a uno. Esta medida describe el trabajo pendiente y no predice los fotogramas por segundo.
- La simulación de Windows y la cola Linux pasaron con AddressSanitizer y UndefinedBehaviorSanitizer. La detección de fugas de LeakSanitizer no pudo ejecutarse bajo las restricciones del entorno. Flutter se ejecutó con el motor de pruebas local porque el lanzador habitual necesita puertos de escucha.

## Antes de publicar una versión

Falta la [verificación en Windows](windows-video-memory.md#verificación-pendiente-en-windows) con el SDK fijado, una GPU física y WARP. Comprobar el color de prueba fuera de pantalla, la transición 720p → 1080p → 4K, la pérdida de contexto, la pausa, el cierre y la memoria tras varias aperturas. Confirmar además la presentación visual con EGL en Linux y la reproducción del paquete de Store instalado. La simulación valida la lógica y los tiempos de vida. Las mediciones de GPU y la presentación física requieren pruebas en los equipos de destino.
