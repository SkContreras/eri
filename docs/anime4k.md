# Calidad adaptativa en el reproductor de escritorio

En Windows y Linux, abre **Ajustes → Avanzado → Vídeo y fuentes → Motor de vídeo → Anime4K**. Para un episodio de **320p en Full HD** elige **Ultra SD**, vuelve a abrir el episodio y pasa a pantalla completa. Para 720p o más empieza con **Equilibrado** y compara con **Alta calidad**. La preferencia se guarda por perfil y fija un máximo para cada sesión.

| Perfil | Restauración habitual | Ampliación máxima | Tratamiento de degradados |
| --- | --- | --- | --- |
| Desactivado (inicial) | Sin cambios | Sin cambios | Conserva los ajustes previos |
| Ligero | Restore S | Sin ampliación neuronal | Tramado ordenado |
| Equilibrado | Restore M o Soft M | CNN S hasta 2× | Tramado fruit y reducción suave de bandas |
| Alta calidad | Restore M o Soft M | CNN M hasta 2× | Tramado fruit y reducción suave de bandas |
| Ultra | Restore L o Soft M | CNN L hasta 2× | Tramado fruit y reducción suave de bandas |
| **Ultra SD** | Limpieza, Soft M o Denoise M, diagonales y CAS | M + S hasta 4× en SD | Reducción suave de bandas y tramado fruit |
| **Anime clásico** | Ajuste de color, ruido, líneas y limpieza temporal según la fuente | Hasta 4× en SD y 2× hasta 576p | Reducción suave de bandas y tramado fruit |
| **Remaster IA** | [Real-CUGAN o Real-ESRGAN XS y V3](remaster.md) según modalidad | 2× hasta 720p. En Máxima calidad, hasta 4× en SD | Ajuste final y CAS suave |
| **Personalizado** | Filtros, color e intensidad seleccionables | Sin ampliación, 2× o hasta 4× en SD | Reducción de bandas opcional |

La mejora funciona en el reproductor interno de episodios en línea y descargados de las ediciones de GitHub y Microsoft Store. El archivo, la calidad HLS, los subtítulos y el decodificador se conservan. Quedan fuera el navegador integrado, los reproductores externos, la reproducción por software, HDR con transferencia PQ o HLG, entradas superiores a 1080p o su equivalente vertical y sesiones que ya tienen shaders configurados.

Mientras se reproduce un episodio, los filtros trabajan en memoria. También puedes [guardar una copia independiente de una descarga](remaster.md). **Remaster IA** y la exportación están disponibles en la edición de GitHub para escritorio. La edición Store conserva la restauración mediante shaders. Si se activa el modo de compatibilidad de Vanguard, Sameeri mantiene la reproducción por CPU y solo ofrece exportación por CPU en la edición de GitHub.

## Comparar en el reproductor

Con la mejora activa, abre los controles y pulsa el icono **Comparar**. Puedes pausar el episodio para examinar los mismos ojos, líneas de pelo o un degradado. El primer toque muestra el original y el segundo recupera los filtros. Se mantienen la posición, el servidor y la preferencia del perfil. La comparación respeta cualquier reducción de carga que se haya aplicado a la sesión.

Al dejar el puntero sobre el botón se ve el motor y, si amplía, el factor neuronal. Cuando mpv facilita los datos también aparecen los milisegundos medios de renderizado por cuadro y el contador acumulado de descartes. El número de la ficha del vídeo sigue describiendo la fuente.

| Aviso | Qué ha ocurrido |
| --- | --- |
| «Solo restauración para este tamaño» | El área visible es demasiado pequeña para que se ejecute la primera ampliación. Las mejoras de tamaño nativo siguen activas. |
| «Calidad ajustada para mantener la fluidez» | El reproductor retiró una etapa costosa o que no pudo verificar. La reducción dura hasta cerrar el reproductor. |
| «Remaster IA no disponible · Se usa Anime4K» | El motor externo, su modelo o la salida del filtro no estaban disponibles. Se usa la ruta de shaders. |
| «Limpieza temporal no disponible · Se usa limpieza espacial» | mpv rechazó el filtro temporal o ya había un filtro de vídeo externo. |

## Tamaño de salida

Eri espera al primer fotograma y mide el área del reproductor en píxeles físicos. Tiene en cuenta el escalado de escritorio, la orientación, la proporción del vídeo, el recorte y la pantalla de la ventana. Al arrastrar los bordes espera 240 ms desde el último cambio de tamaño. La ficha del episodio sigue indicando la resolución original.

| Fuente | Área del vídeo en píxeles físicos | Resultado |
| --- | --- | --- |
| 568 × 320, Ultra SD | 1920 × 1080 | M genera 1136 × 640, S genera 2272 × 1280, Spline36 ajusta a 1917 × 1080 |
| 640 × 360, Ultra SD | 1280 × 720 | Solo la primera ampliación a 1280 × 720 |
| 854 × 480, Ultra SD | 1920 × 1080 | Una CNN hasta 1708 × 960 y ajuste final del reproductor |
| 1280 × 720 | 1280 × 720 en un monitor 4K | Restauración a 1280 × 720 |
| 1280 × 720 | 1536 × 864 | Restauración a 1280 × 720 |
| 1280 × 720 | 1920 × 1080 | Ampliación y reducción a 1920 × 1080 |
| 1920 × 1080 | 2560 × 1440 | Ampliación y reducción a 2560 × 1440 |
| 1920 × 1080 | 3840 × 2160 | Ampliación a 3840 × 2160 |

La ampliación neuronal requiere **más de 1,2× en ambos ejes** de la imagen visible y del plano codificado. La segunda pasada exige **más de 2,4× en ambos ejes**, fuente de hasta 960 × 480, perfil compatible y cadencia conocida de hasta 30,1 fps efectivos. Se comprueban los píxeles disponibles antes de reservar la textura. El intermedio 4× se queda dentro del renderizador y mpv reduce a la textura necesaria mediante Spline36. Una fuente de 480p en 1080p normalmente solo necesita una CNN. Por encima de los límites del perfil y en vídeo girado o anamórfico se usa el perfil convencional de Alta calidad o uno más ligero. Eri comprueba el resultado con `video.rect` tras dar tiempo a que Flutter reciba la textura nueva. Al detener el episodio espera dimensiones válidas antes de volver a pedir cambios.

En Windows se conserva la composición con Skia y la gestión de recursos de Direct3D de [media_kit_video.patch](../windows/media_kit_video.patch).

## Restauración de vídeo

**Ultra SD** está pensado para entradas de 240p a 480p. Tras la corrección de color, el filtro de bloques suaviza saltos pequeños entre dos regiones planas a ambos lados de una cuadrícula de ocho píxeles. El filtro de croma limita su mezcla por las diferencias de luminancia y color. El antialiasing se aplica en la dirección de las diagonales. Se limitan los halos y se restauran las líneas con Soft M antes de la primera CNN M. En material con ruido o compresión se emplea Upscale Denoise M, que realiza la limpieza y la primera ampliación juntas. Si procede, se añade la CNN S. CAS se aplica sobre la imagen escalada con una mezcla del 25 %, o del 15 % en Anime clásico y con un modelo de IA.

**Análisis automático.** Sameeri evalúa una muestra del fotograma sin subtítulos ni shaders propios. Lee píxeles BGR0 en memoria y descarta la imagen tras calcular los indicadores. Compara los bordes de bloques con el interior, busca ruido en regiones casi uniformes y estima los percentiles de luminancia, la saturación y la dominante de zonas neutras. Si el inicio es oscuro o uniforme puede reintentar la medición. Si no obtiene una muestra útil, conserva los ajustes base y las pistas de compresión de los metadatos. Mantiene el resultado durante la reproducción y lo recalcula si cambia la resolución HLS. Esta estabilidad evita que el balance de blancos varíe entre planos, aunque una muestra inicial atípica puede sesgar los ajustes.

**Anime clásico** refuerza la limpieza de croma. Ante señales de ruido o bloques, intenta aplicar el filtro temporal adaptativo de FFmpeg en una ventana de cinco fotogramas antes de la cadena GLSL. El filtro limita las diferencias entre vecinos para reducir las estelas. Puede añadir latencia y suavizar detalles en movimiento. Requiere una ruta de decodificación con copia y un filtro compatible en mpv.

**Personalizado.** Abre **Restauración de vídeo** junto al selector de Anime4K. Ajusta la escala máxima, la restauración de líneas, los halos, las bandas, la limpieza temporal, los bloques, el croma, las diagonales y la nitidez CAS. En color SDR puedes cambiar nivel de negro, balance frío/cálido, intensidad selectiva de color, gamma y contraste. Solo selecciona una conversión entre BT.601 y BT.709 si conoces una interpretación incorrecta de la fuente. Por defecto se mantiene la matriz original. La corrección automática suma ajustes pequeños a los manuales. Desactiva **Analizar la imagen** para emplear solo tus valores. Pulsa **Guardar** y vuelve a abrir el episodio.

Los perfiles especializados gestionan su propio acabado. El control **Detalle de vídeo** de los perfiles anteriores sigue siendo independiente.

## Selección de filtros

- Desde Equilibrado se carga Clamp Highlights antes de las redes neuronales para limitar los halos. Para 720p o menos se prioriza Soft M. En vídeos de mayor resolución se emplea Restore M o L.
- Si la pista ofrece resolución, tasa de bits de vídeo y frecuencia compatibles, Eri estima los bits por píxel y fotograma. Por debajo de 0,025 para AV1, HEVC o VP9 y de 0,04 para los demás códecs, usa Upscale Denoise S o M en una sola etapa. Sin ampliación elige Soft M. Son umbrales orientativos. La velocidad de descarga no interviene en esta decisión.
- Para el escalado convencional se usan Spline36 en Equilibrado y EWA LanczosSharp en Alta calidad y Ultra. Para reducir la imagen se emplean Mitchell o Catmull-Rom, con corrección de reducción. El color submuestreado se interpola con Spline36.
- El suavizado de bandas usa una pasada y radio 16. Se omite en los formatos detectados de 10 bits o más. El tramado espacial permanece activo y el temporal se desactiva.
- La sesión solicita únicamente las propiedades disponibles en su versión de mpv. Al retirar los filtros recupera los valores previos y respeta cambios posteriores de otros componentes.

## Protección de la reproducción

Los vídeos de 48 fps efectivos o más se limitan a Equilibrado. Por encima de 30,1 fps efectivos se limita Ultra y los perfiles especializados a Alta calidad. Los perfiles especializados también esperan la confirmación de la frecuencia antes de activar sus filtros adicionales. El cálculo incluye la velocidad de reproducción.

Cada dos segundos se comprueba el reloj, el desfase de audio y los cuadros descartados. Si mpv ofrece los tiempos de las etapas de renderizado, se suman los promedios de `vo-passes/fresh` y se comparan con el tiempo disponible por fotograma. El objetivo del 70 % equivale a unos 29 ms a 24 fps o 11,7 ms a 60 fps. Esta estimación mide tiempo de renderizado. El porcentaje de ocupación de la GPU puede ser distinto.

Tras dos intervalos seguidos por encima del presupuesto o con cuatro o más cuadros perdidos por intervalo, el reproductor reduce el perfil. Puede pasar de Ultra a Alta calidad, Equilibrado, Ligero y finalmente vídeo original. Los recortes por sobrecarga duran hasta cerrar el reproductor para evitar cambios repetitivos. Las pausas, las esperas de carga y los saltos grandes interrumpen el conteo.

Para activar Anime4K se comprueban el decodificador de mpv (`hwdec-current`) y el [renderizador de la textura actual](windows-video-memory.md#estado-de-la-salida). Una salida por CPU, un identificador desconocido o la pérdida de aceleración dejan el vídeo original. El guardado de la preferencia se mantiene independiente de esta decisión.

Dos intervalos normales seguidos con el audio avanzando y sin nuevas entregas de vídeo también desactivan el filtro. Una pausa, el almacenamiento en búfer, un salto, una ventana oculta o un cambio de textura interrumpen ese recuento. Se mantienen las comprobaciones del reloj detenido y del desfase sostenido de al menos 0,5 segundos.

Cada cambio de tamaño inicia un plazo de ocho segundos desde que termina `setSize`. Un temporizador independiente de los sondeos solicita la comprobación al vencer el plazo. El reproductor comprueba primero el tamaño ya solicitado, aunque el usuario siga arrastrando la ventana y se haya aplazado el cálculo de la siguiente resolución. Si el tamaño sigue ausente o es distinto, Eri restaura el original y cancela las comprobaciones. La falta de presupuesto de DXGI permite seguir mostrando el tamaño anterior durante la espera y nunca renueva el plazo. Las entradas `[Anime4K] texture` registran el tamaño solicitado (`expected`), el observado (`actual`), el tiempo y el estado (`waiting`, `deferred`, `ready` o `timeout`).

## Verificación

Con la versión de Flutter fijada en `.fvmrc`, ejecuta desde la raíz del repositorio

```sh
flutter pub get --enforce-lockfile
flutter test --no-pub test/episode_anime4k_test.dart test/restoration_test.dart test/episode_remaster_test.dart test/episode_render_mode_test.dart test/episode_player_initialization_test.dart test/settings_organization_test.dart
python3 -m unittest discover -s store -p test_desktop_msix.py
```

En Windows usa `flutter run -d windows --release` y en Linux `flutter run -d linux --release`. Compara el mismo fragmento con los filtros apagados, en Equilibrado y en Alta calidad. Observa degradados oscuros, líneas finas, subtítulos y paneos. Alterna 720p y 1080p, cambia de monitor y de escala de escritorio, entra y sal de pantalla completa y vuelve a Inicio. Repite con una descarga. Comprueba que no hay parpadeo al cerrar y que la interfaz responde. El registro `[Anime4K]` indica el perfil, el tipo de filtro y las dimensiones solicitadas.

Los diez shaders GLSL de [Anime4K de bloc97](https://github.com/bloc97/Anime4K/tree/7684e9586f8dcc738af08a1cdceb024cc184f426/glsl) conservan sus licencias MIT. Se empaquetan con la aplicación y se copian a una carpeta temporal bajo demanda una sola vez por sesión. Consulta también el [manual de mpv](https://mpv.io/manual/stable/#options-glsl-shaders).

## Comparar durante el episodio

En Windows y Linux, el reproductor integrado muestra **Anime4K** junto a la resolución o **4K** en ventanas estrechas. Pausa una escena y pulsa el botón para alternar sin recargar el episodio. El interruptor azul indica que se aplicó la cadena. Pasa el cursor por encima para distinguir restauración de reescalado. El círculo de espera indica que la textura aún no está confirmada. Una × indica que el filtro no está disponible y el mensaje explica el motivo.

El cambio solo afecta a ese reproductor. Al abrir uno nuevo se usa la preferencia guardada. Si estaba desactivada, la primera pulsación prueba el nivel Equilibrado. Al comparar se retiran los filtros y se restauran las opciones de mpv conservando el tamaño de salida confirmado mientras no cambien la fuente ni el espacio disponible. Así se puede comparar el mismo cuadro en pausa. La protección de Vanguard, la ausencia de aceleración y los límites de rendimiento siguen teniendo prioridad.

## Detalle de vídeo en Windows y Linux

En la misma sección de ajustes, **Detalle de vídeo** guarda la elección por perfil. Se aplica al volver a abrir el reproductor. Empieza por **Alta calidad → Color · CfL** para comparar contornos de color. Deja **Estándar** si el equipo ya pierde fotogramas.

| Opción | Comportamiento |
| --- | --- |
| Estándar, inicial | Conserva el perfil de Anime4K elegido. |
| Color | CfL Lite reconstruye el color de planos 4:2:0 con ayuda de la luminancia. También funciona a tamaño nativo. |
| Acabado | En una reducción del intermedio 2× usa Mitchell y una corrección local de contraste basada en SSIM. A 2× exactos aplica CAS ligero una sola vez, sin cambiar dimensiones. |
| Adaptativo | Usa CfL cuando procede y añade CAS solo a 2× exactos. La corrección SSIM queda en Acabado. |
| ArtCNN C4F16, experimental | Sustituye la cadena completa de Anime4K cuando ambos ejes superan 1,3×. En otros tamaños se mantiene el perfil habitual. |

Estos extras requieren Alta calidad o Ultra, SDR, un formato YUV reconocido, píxeles cuadrados sin rotación y entre 1 y 30,1 fps efectivos. Se omiten si la pista parece muy comprimida o la salida excede 3 686 400 píxeles (2560 × 1440). Si falta información sobre la frecuencia o el formato, se conserva el perfil estándar. La estimación de compresión solo interviene si se conoce la tasa de bits de la pista.

Si hay sobrecarga sostenida, primero se retiran los extras. En ArtCNN se pasa directamente a Equilibrado. Si mpv informa nombres de etapas y faltan los filtros solicitados en dos muestras activas, se vuelve al perfil estándar. Un rechazo al instalar la cadena opcional también activa ese respaldo. El reproductor conserva la textura si el tamaño permanece igual y evita reintentar los extras durante la misma sesión.

### Referencias y adaptaciones

- [CfL Prediction Lite](https://github.com/Artoriuz/glsl-chroma-from-luma-prediction/blob/066dff964b83aa34e893de25d590874bf8c8e94f/CfL_Prediction_Lite.glsl) conserva la ruta de muestreo directo para evitar matrices multidimensionales en OpenGL antiguo. Las varianzas usan multiplicaciones y la textura de luminancia reducida usa un solo canal.
- [ArtCNN C4F16](https://github.com/Artoriuz/ArtCNN/blob/44ae4bdfe8b1ec2c7940c431ceb9a4670196d605/ArtCNN_C4F16.glsl) usa la versión de fragmentos. La última etapa declara un solo componente LUMA para que mpv pueda combinarlo con los dos de croma. Los pesos se conservan.
- [FidelityFX CAS](https://github.com/GPUOpen-Effects/FidelityFX-CAS) se adapta a cinco muestras, luz lineal aproximada, límite de contraste local y mezcla al 35 % en el acabado anterior. Los nuevos perfiles ajustan la mezcla por separado. Se conservan los avisos de licencia en los shaders de terceros.
- [Perceptually Based Downscaling of Images](https://www.research-collection.ethz.ch/entities/publication/a663e77c-86b3-4d70-96a2-a5dd6d4bdc92) inspira la reducción. La implementación propia aproxima el término de contraste de SSIM con ventanas de 3 × 3 antes y después del escalador. Limita la ganancia a 1,25 y la variación de luminancia a ±0,025. Se ejecuta en una pasada y reutiliza PREKERNEL.

## Comparación reproducible

Se requiere Python 3.9 o superior, FFmpeg con libx264 y mpv con Lua y OpenGL en el PATH. Se puede usar también [vmaf 3.0.0](https://github.com/Netflix/vmaf/tree/v3.0.0/libvmaf) para obtener VMAF y CAMBI. Los comandos funcionan desde la raíz del repositorio. En Windows se puede usar `py -3` en lugar de `python3`.

```sh
python3 scripts/video_benchmark.py --output resultados-patron
python3 scripts/video_benchmark.py --ultra-sd --width 568 --height 320 --output resultados-sd
python3 scripts/video_benchmark.py --reference referencia.png --width 960 --height 540 --seconds 10 --hwdec auto-copy --vram --output resultados-imagen
python3 scripts/video_benchmark.py --motion --reference escena.mp4 --width 960 --height 540 --seconds 20 --hwdec auto-copy --vram --output resultados-movimiento
```

Usa una imagen o un clip local propio, preferentemente con la misma proporción de aspecto. Elige un tamaño que quepa en pantalla a 2×. El programa escribe las capturas y `metrics.json` en la carpeta indicada. Mantén la ventana visible. No subas capturas privadas al repositorio.

El programa genera una fuente H.264 4:2:0 a 24 fps con audio silencioso y compara seis cadenas a 1,5× y 2×. Verifica el tamaño de salida y busca las etapas finales en `vo-passes`. En modo fijo compara el mismo fotograma con la referencia mediante SSIM y PSNR en YUV 4:4:4. VMAF y CAMBI usan YUV 4:2:0 si hay herramientas compatibles. En movimiento mide rendimiento y omite las puntuaciones de imagen porque la captura y la referencia podrían corresponder a tiempos distintos.

En el patrón a 1,5×, CfL sobre Alta calidad dio mayor SSIM y VMAF que combinar además la reducción perceptual. Por eso el modo Adaptativo evita esa pasada. La fila `detalle` del comparador conserva la combinación completa como control. A 2× coincide con Adaptativo. Estas observaciones se limitan al patrón de referencia.

La mediana y el percentil 95 corresponden a muestras de la suma de los promedios de las etapas de renderizado de mpv. El informe incluye la variación del contador de descartes y el mayor desfase A/V absoluto observado, en segundos. Con `--vram` se intenta leer la memoria dedicada del proceso una vez al finalizar las mediciones, mediante DRM en Linux o los contadores de GPU de Windows. Un valor nulo indica que la métrica no estuvo disponible. Los contadores de la GPU y la memoria compartida varían según el controlador.

De forma predeterminada se utiliza `--vo gpu`. La verificación automatizada emplea `--vo gpu-next` con Mesa por software en Debian 13 y una pantalla virtual aislada. Los tiempos de GPU se omiten con `LIBGL_ALWAYS_SOFTWARE=1` porque los temporizadores del controlador virtual pueden devolver valores incoherentes. Sirve para detectar errores de compilación, filtros omitidos y fallos de captura. La prueba falla ante una captura negra o un SSIM inferior a 0,75 sobre el patrón conocido. Las cifras sobre patrones sintéticos de baja resolución no predicen el rendimiento del reproductor Flutter ni la percepción de un episodio en una GPU concreta.

### Medir la doble pasada a 320p

El modo `--ultra-sd` fija cuatro cadenas y usa el mismo tamaño final para todas. El control de una CNN monta las mismas etapas de limpieza y nitidez que la variante de dos. La prueba con reducción de ruido además cambia la limpieza, la primera CNN y el suavizado de bandas. Para aislar la segunda pasada compara las dos filas centrales.

Para capturar la textura mediante la API de renderizado de libmpv, Linux requiere también un compilador C, pkg-config, EGL, libepoxy y las cabeceras de libmpv. El ensayo usa decodificación por software y una superficie EGL sin pantalla. Funciona con el reproductor cerrado.

```sh
cc -std=c11 -Wall -Wextra -Werror tools/video_quality/render_mpv.c -o /tmp/render_mpv $(pkg-config --cflags --libs mpv epoxy egl)
LIBGL_ALWAYS_SOFTWARE=1 python3 tools/video_quality/check_signals.py /tmp/render_mpv
LIBGL_ALWAYS_SOFTWARE=1 python3 scripts/video_benchmark.py --libmpv /tmp/render_mpv --ultra-sd --width 568 --height 320 --output resultados-libmpv
```

La prueba de selectividad usa patrones sin pérdidas. En la prueba de bloques, el salto medio de luminancia en la cuadrícula bajó de 9,34 a 6,61 sobre 255, mientras que el salto del borde fuerte se mantuvo en 101,26. La desviación del indicador de croma rojo menos azul bajó de 14,49 a 3,18. También se verifican el nivel de negro, la identidad del color neutro y el efecto del antialiasing sobre diagonales, bordes axiales y trazos de un píxel.

En [la comparación con Arch Linux, libmpv y Mesa por software](https://github.com/SkContreras/eri/actions/runs/52200961007), la entrada de 568 × 320 se obtuvo comprimiendo un patrón estático de 1916 × 1080. La prueba redondea a anchura par para las métricas en 4:2:0.

| Cadena | VMAF ↑ | SSIM ↑ | CAMBI ↓ |
| --- | ---: | ---: | ---: |
| Sin filtros | 47,96 | 0,965002 | 0,207 |
| Una CNN | 62,29 | 0,968692 | 0,135 |
| Ultra SD | 66,52 | 0,968166 | 0,216 |
| Ultra SD con reducción de ruido | 68,04 | 0,968965 | 0,431 |

En este patrón la segunda CNN mejoró VMAF, con una pequeña pérdida de SSIM y un aumento del indicador de bandas. Para valorar el resultado en un episodio real conviene comparar fondos, letras pequeñas, líneas finas y escenas con movimiento. La prueba no mide los FPS de una GPU física.

El trabajo con Debian comprueba las etapas de `gpu-next` y las capturas de movimiento. En los ensayos con libmpv integrado y Mesa 25 por software, Ubuntu y Debian produjeron capturas negras intermitentes incluso sin shaders. Por ello la prueba de textura integrada usa Arch y mantiene el umbral de SSIM. Una imagen negra en el control sin filtros invalida la comparación.
