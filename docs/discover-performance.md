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

### Tamaño de descarga en Descubrir

La cuadrícula usa el ancho físico interior de la tarjeta, con el límite del
perfil, para elegir una variante antes de pedir la imagen. Una tarjeta de
170 píxeles lógicos en Equilibrado usa la variante de 230 px de AniList a
escala 1 y la de 460 px a escala 2. En el segundo caso se decodifica hasta
320 px de ancho. Cambiar las columnas en Apariencia también ajusta la elección.

| Origen | Ancho de la variante | Tope en Económico |
| --- | --- | --- |
| AniList | 100, 230 o 460 px | 230 px |
| MangaDex | 256 o 512 px | 256 px |

Cuando AniList solo ofrece la portada estándar (nombres como `b20605-…`
o `n20605-…`), Eri conserva el tamaño medio sin consultar una ruta grande
que podría no existir. Respeta una dirección grande explícita de la fuente.

Eri reconoce las rutas públicas de esos dos proveedores. Conserva las
direcciones firmadas y las de otros sitios sin cambiar su ruta. Si falla
una variante, intenta la imagen original. La alternativa solo se monta tras
el fallo. Se mantienen la caché de disco y los límites de decodificación.

Si la fuente carece de portada, los metadatos de AniList pueden aportar una
cuando el usuario los ha habilitado y coinciden el estreno verificado y el
identificador de la imagen. Una coincidencia solo por nombre es insuficiente.
Una miniatura con dimensiones explícitas en el nombre puede sustituirse si
queda pequeña. Una portada normal se mantiene cuando llegan metadatos tarde.

### Filtros y carga

**Filtros** reúne tipo de contenido, categoría, año y orden. **Aplicar**
confirma todos los cambios a la vez. Cerrar el panel descarta el borrador.
El orden se aplica a la lista cargada. Cuando se cambia de categoría o de
año, las fuentes que filtran localmente conservan sus páginas completadas.
Las etiquetas bajo la búsqueda permiten retirar un criterio individual.

Un fallo parcial deja el catálogo visible. **Por fuente** mantiene el acceso
al reintento. Si la lista queda vacía tras un fallo, también se puede
reintentar desde la vista principal. En Preferencias se puede consultar el
estado de la carga de metadatos.

### Uso de memoria y paletas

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

## Red de extensiones

En **Ajustes → Avanzado → Extensiones y red** se pueden elegir 3, 5 o 6 fuentes simultáneas y activar
la preconexión. El valor inicial es 5. Si aparecen respuestas HTTP 429 o el
equipo tiene poca memoria, se puede bajar a 3. El límite se aplica al
planificador compartido. Cada extensión conserva su cola de ejecución en
serie. Al reducir el límite, las tareas en curso pueden terminar.

El visor de red de las extensiones muestra el servidor, el estado o el fallo,
la espera de la operación, la duración de la petición, el tramo HTTP y la
decodificación UTF-8. El tramo HTTP abarca desde la entrada al adaptador
hasta la recepción del cuerpo. La duración total ya incluye ese tramo y la
decodificación. La espera pertenece a toda la operación y puede repetirse
en varias filas. La consola registra una vez el procesamiento final de JSON y
portadas. Las páginas importadas conservan su transporte aislado y solo
informan del host, el resultado, la espera y el tiempo total.

### Pruebas locales del 12 de diciembre de 2026

Se probaron diez extensiones de prueba con máquinas QuickJS distintas,
el puente de Eri y un servidor local con retardos por fuente de 40 a 79 ms.
Tras calentar las máquinas, se alternaron tres rondas por límite. La memoria
es el pico de RSS observado cada 5 ms en el proceso completo de prueba.
Una ronda adicional simuló un servidor que responde con 429 si recibe más
de cinco peticiones simultáneas.

| Operaciones | Mediana de las 10 fuentes | Pico de RSS | 429 sin restricción | 429 con límite de 5 |
| ---: | ---: | ---: | ---: | ---: |
| 3 | 303,7 ms | 317,1 MiB | 0 | 0 |
| 5 | 200,4 ms | 322,1 MiB | 0 | 0 |
| 6 | 198,6 ms | 319,0 MiB | 0 | 2 |

Cinco operaciones redujeron el tiempo un 34 % en esta prueba. La variación de
RSS incluye el resto del proceso. Los tiempos y los límites de servidores
externos dependen de cada sitio y conexión.

| Prueba | Observación y decisión |
| --- | --- |
| Conexión sin respuesta TLS | La siguiente operación de la cola empezó en 9,007 s. El cliente usa 9 s para conectar. Las extensiones pueden fijar su propio plazo. Descubrir conserva los topes de 12 s por petición y 15 s por operación. Fuera de Descubrir, la espera de recepción predeterminada de las extensiones es de 30 s. |
| Segunda búsqueda tras 17 s | Se verificó la identidad de la conexión en el servidor. Dio 5.9.2 sin configurar (3 s) y 15 s abrieron otra conexión. Tanto 60 como 120 s reutilizaron la conexión directa. Se eligieron 60 s. SOCKS5 mantuvo la ruta y abrió un túnel nuevo en los cuatro casos. Al cambiar de proxy se retiran las conexiones anteriores. |
| Preconexión | En cinco repeticiones por opción, la mediana fue de 11,2 ms en frío y 5,4 ms tras un HEAD previo. Contando ese HEAD fueron 15,5 ms. Se deja desactivada. Al habilitarla se envía como máximo un HEAD por origen HTTPS permitido al abrir la vista, sin cookies ni redirecciones, solo en conexión directa. |
| Cookies | Cien cambios de sesión pasaron de 101 escrituras a 2. Se recuperó el último valor desde otro proceso. Se agrupan cambios durante 2 s y se guardan también al pausar, al salir y al editar o borrar cookies manualmente. Un cierre forzado puede perder los cambios aún en memoria. |
| HTTP/2 | Con 21 peticiones secuenciales y conexión directa ya abierta, la mediana fue de 3,8 ms con el adaptador habitual y 48,7 ms con dio_http2_adapter 2.9.0. Al activar SOCKS5, el servidor vio llegar HTTP/2 por conexión directa. El adaptador se conserva solo en el proyecto de pruebas. |

### Repetir las mediciones

Desde la raíz, en Linux x64 con Flutter 3.50.1, Node.js, OpenSSL y las
herramientas de compilación de QuickJS instaladas, ejecutar los siguientes
comandos. Los servidores de prueba solo escuchan en la interfaz local. El
certificado temporal se carga en el proceso de prueba.

```sh
flutter pub get --enforce-lockfile
tools/build_quickjs_test_library.sh
export LIBQUICKJSC_TEST_PATH="$PWD/build/quickjs-native-test/libquickjs_c_bridge_plugin.so"
flutter test --no-pub --reporter expanded test/discover_network_test.dart test/discover_network_native_test.dart
(cd tools/network_bench && flutter pub get --enforce-lockfile && ./run.sh)
```
