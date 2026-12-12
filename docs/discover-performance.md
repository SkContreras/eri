# Descubrir: perfiles de rendimiento (H8)

El selector de Preferencias de Descubrir y el de Configuración de Inicio
comparten `SettingKey.homePerformanceProfile`. Cambiar uno cambia el otro.
No es necesario migrar los perfiles existentes. Equilibrado es el valor
predeterminado para una preferencia desconocida. La autorización de AniList
es independiente y no cambia al elegir un perfil.

| Recurso | Económico | Equilibrado | Cinematográfico |
| --- | ---: | ---: | ---: |
| Miniatura decodificada (máximo) | 256 × 384 | 320 × 512 | 384 × 576 |
| RGBA teórico por miniatura al máximo | 384 KiB | 640 KiB | 864 KiB |
| Paletas retenidas | 0 | 64 | 96 |
| Extracciones pendientes (incluida activa) | 0 | 12 | 32 |
| Extracciones simultáneas | 0 | 1 | 1 |
| Cache extent lógico del catálogo | 100 px | 220 px | 220 px |
| Zoom de interacción máximo | 1.00 | 1.028 | 1.04 |
| Transición ambiental | desactivada | 240 ms | 420 ms |
| Reflejos radiales del panel | 0 | 2 | 3 |
| Reflejos diagonales | 0 | 0 | 2 |

El modo económico conserva bordes, texto legible, respuesta de foco y selección,
pero no realiza muestreo de las imágenes, no pinta iluminación dinámica ni
sombras decorativas locales y no ejecuta las transiciones personalizadas.
Los otros modos reutilizan la miniatura visible y muestrean 32 × 48 píxeles;
no descargan una portada distinta para extraer colores.

La cuadrícula crea las tarjetas visibles y las del margen de precarga del
perfil. Cuando una tarjeta sale de esa zona, Flutter puede desmontarla.
Las pestañas que quedan ocultas conservan la posición de la lista y desmontan
sus imágenes. Al volver, la app vuelve a decodificar las portadas necesarias
y puede reutilizar las descargas que siguen en disco.

`DiscoverThumbnail` multiplica las dimensiones interiores de la tarjeta por la
escala de pantalla y redondea cada límite al píxel superior. Respeta los topes
del perfil, la proporción del original y su tamaño máximo. Por ejemplo, una
celda de 150 × 220 a escala 1 solicita hasta 150 × 220 píxeles. Si la proporción
es distinta, `ResizeImagePolicy.fit` puede producir una dimensión menor.
Las imágenes de detalle a resolución completa conservan su cargador.

Cuando se desconecta el último oyente de una miniatura, se libera solo su
entrada de `ImageCache`. Si hay una descarga en curso, el oyente de la caché
puede recibir el primer cuadro y liberarlo al terminar. Otra tarjeta que usa la
misma imagen y el mismo tamaño mantiene su propia suscripción. La extracción
de colores aprovecha el cuadro mostrado incluso con movimiento reducido.

La cola de paletas pertenece a Descubrir. Se libera cuando el catálogo deja
de estar activo (ciclo de vida de aplicación o TickerMode) y al elegir Económico.
Una lectura nativa iniciada puede terminar, pero no publica una paleta obsoleta
ni permite iniciar una segunda extracción simultánea. Al volver se reanuda
el procesamiento según el perfil actual. La opción de movimiento reducido
del sistema y el ajuste existente de animaciones cinematográficas desactivan
las transiciones personalizadas y el zoom; no desactivan los controles.
La decoración general de la ventana (fuera de Descubrir) conserva su propio
sistema de paletas.

## Prueba de desplazamiento y pintado

Medición del 12 de diciembre de 2026 en Linux con Flutter 3.50.1.
Se ejecutó la misma prueba sobre [la versión de referencia](https://github.com/SkContreras/eri/commit/50475d89fd611384e7856a6385f5904f93fccc07)
y con los cambios de renderizado. La cuadrícula de prueba muestra cuatro
portadas sintéticas de 150 × 220 a escala 1. Avanza por 16 grupos sin margen de
precarga. La tabla recoge el máximo de las muestras tomadas después de
estabilizar cada grupo y una muestra después de cerrar.

| Medición | Referencia | Con los cambios |
| --- | ---: | ---: |
| Límite solicitado por portada | 192 × 256 | 150 × 220 |
| Máximo observado en la caché de imágenes | 12 MiB | 528 000 bytes (≈ 516 KiB) |
| Caché de la prueba al cerrar | 12 MiB | 0 bytes |
| Pintados del borde en ocho cuadros de animación | 8 | 8 |
| Pintados de la imagen en esos cuadros | 8 | 0 |
| Pintados del título y la fuente en esos cuadros | 16 | 0 |

El contador `debugOnProfilePaint` identifica el borde, la imagen y ambos textos
de una tarjeta al pasar el puntero. La traza de la máquina virtual de Dart,
obtenida con el servicio de DevTools y el seguimiento de construcción y
pintado, confirmó los recuentos de `RenderImage` y `RenderParagraph`. En las
dos versiones, las ocho transiciones de escala se ejecutaron sin reconstruir
`DiscoverThumbnail`. Las tarjetas con animación usan dos capas independientes
para la imagen y el texto. En el perfil económico se omiten esas capas.

La prueba con un PNG local de 600 × 880 produjo 150 × 220, 225 × 330 y
300 × 440 píxeles a escalas 1, 1,5 y 2. Otra prueba recorre el catálogo real
con 240 títulos de prueba y verifica que se desmonta la primera tarjeta al
llegar al final.

```sh
flutter test --reporter expanded test/discover_rendering_test.dart test/discover_performance_test.dart
```

El máximo depende del número de celdas visibles y del margen de precarga.
Las cifras miden entradas decodificadas en `ImageCache`. Quedan fuera el
consumo total del proceso, la memoria de la GPU y los picos entre muestras.
Los ocho cuadros se avanzan con un reloj de prueba. Para verificar 60 o
120 fps hace falta medir los tiempos reales en el equipo de destino.

## Validación y medición local

CI ejecuta las suites de Descubrir y cuatro capturas de referencia. Para medir
en un equipo real, ejecutar desde la raíz del repositorio (Linux, dependencias
nativas instaladas):

```sh
flutter pub get
flutter run -d linux --profile
```

En la misma ventana y con el mismo catálogo, comparar los tres perfiles
después de una carga inicial, con desplazamiento repetido y cambios rápidos
de foco. En DevTools Performance registrar los tiempos de UI y raster,
los fotogramas que exceden el presupuesto de refresco y la actividad de
memoria; observar RSS y GPU con las herramientas del sistema. Comparar también
una sesión caliente y una fría, separando el tiempo de red de la renderización.
No interpretar los presupuestos RGBA de la tabla como RSS ni VRAM total:
Flutter, cachés, texturas, imágenes retenidas, el compositor y el sistema
añaden otras asignaciones. Los resultados reales deben medirse en cada equipo.
