# Auditoría previa al lanzamiento de Eri

**Revisión en curso — 28 de diciembre de 2026, hora de Matamoros.** La rama `perf/auditoria-prelanzamiento` parte de [`feat/perfil-vitrina` en `5938d77`](https://github.com/SkContreras/eri/commit/5938d7739f56d92829b354f66d6290bb025b8f98). El [primer avance](https://github.com/SkContreras/eri/commit/3a691ee3bf59317e055f62e16ad1b8264552fd9e) dejó 64 archivos de código y pruebas revisados. La versión sigue en `0.1.28+28`. La auditoría no altera producción, el esquema de Supabase, las reglas de XP ni el catálogo de 50 logros.

**Recomendación** — Mantener este avance en revisión hasta completar las comprobaciones de red, reproducción nativa y compilación de las plataformas de destino.

## Segunda pasada

| Caso medido | Primera pasada | Segunda pasada |
| --- | ---: | ---: |
| Tarjetas preparadas en la vista inicial del repositorio con 1.000 extensiones y 560 píxeles de ancho | 1.000 | 3 |
| Lecturas de Hive para añadir un grupo de actividad al superar el límite de 200, con índice cargado | 202 | 1 |
| Mediana de 32.000 consultas de estado sin descargas en la biblioteca | 8,707 ms | 0,589 ms |
| Mediana de 32.000 muestras de reproducción continua simulada | 17,323 ms | 0,585 ms |
| Bloques duplicados de al menos 78 tokens en Dart | 4 | 2 |
| Cuerpos idénticos de funciones de al menos 32 tokens | 3 | 0 |

Los dos ensayos de tiempo alternan las implementaciones en un mismo proceso con cuatro rondas de calentamiento y nueve medidas. El recuento de tarjetas usa las entradas distintas cuyo icono se consultó durante la construcción inicial. La prueba de Hive cuenta llamadas a la caja de datos. Una primera apertura del historial todavía puede leer los registros existentes para reconstruir el índice.

- [Repositorio de extensiones](../test/extension_repository_layout_test.dart). Los filtros se aplican antes de crear tarjetas. Las filas mantienen su estado cuando cambia su posición. Escritorio y móvil comparten las acciones, incluido el bloqueo de pulsaciones repetidas durante una desinstalación.
- [Descargas](../test/episode_download_lookup_test.dart). Un botón sin solicitud ya no abre el almacenamiento. Las consultas distinguen entre alias de un archivo y copias distintas. La biblioteca reutiliza el orden durante el progreso y lo recalcula al añadir o eliminar una descarga.
- [Reproducción](../test/playback_resource_lifecycle_test.dart). Al desactivar las recomendaciones se detiene su temporizador. La supervisión de calidad continúa. El historial prolonga el último intervalo si el usuario sigue viendo el episodio. En la comparación con la implementación anterior coincidieron 50.000 cambios de posición y 10.000 casos de intervalos desordenados o recortados.
- [Actividad local](../test/home_activity_store_test.dart). El índice conserva solo claves internas y fechas. La migración, el borrado, los fallos al borrar y la expulsión de grupos antiguos actualizan o invalidan el índice.
- [Colas de operaciones](../test/serial_task_queue_test.dart). Siete implementaciones comparten un mecanismo de ejecución. Cada servicio usa su propia cola. Un fallo se entrega al solicitante y una espera agotada no permite adelantar una escritura pendiente. Pasaron 133 pruebas y mediciones de integración de este grupo. Se omitió una prueba con el disco lleno.
- Los dos bloques largos restantes son declaraciones de parámetros del resolvedor de tráileres y delegaciones de controles de música a dos reproductores distintos. Ninguno duplica una solicitud ni reproduce contenido por segunda vez.

## Fallos corregidos en el primer avance

| Prioridad | Qué ocurría | Corrección y prueba de regresión |
| --- | --- | --- |
| Alta | Al cambiar de cuenta, AniList podía seguir mostrando tarjetas del perfil anterior durante la carga. | Se descarta la vista anterior por generación y se cancelan las peticiones obsoletas. [Cambio de cuenta](../test/tracking_data_lifecycle_test.dart) |
| Alta | Una página vacía o repetida podía borrar resultados ya visibles al vaciar la misma lista que se quería conservar. | La búsqueda sustituye la referencia sin vaciar la colección. [Paginación y navegación](../test/discover_route_lifecycle_test.dart) |
| Alta | En cómics y novelas, un capítulo lento podía sustituir al recién abierto. Quedaban tareas y avisos después de salir. | Cancelación al cambiar de capítulo o cerrar, comprobación de vigencia y liberación de suscripciones. [Ciclo de vida del lector](../test/reader_lifecycle_test.dart) |
| Alta | Cerrar un error del reproductor podía sacar al usuario de la pantalla de vídeo. | Los controles de escritorio y móvil cierran el diálogo correcto y comparten el reintento. [Estado de la fuente](../test/video_source_status_test.dart) |
| Media | La galería construía decenas de imágenes antes de conocer su ancho. Repetía el fondo principal y ocultaba los demás si faltaba. | Miniaturas con espacio reservado, originales al ampliar, rutas únicas y retratos sin solicitudes vacías. Las cabeceras de la extensión se conservan solo para su propia portada. [Galería](../test/detail_gallery_test.dart) |
| Media | Dos implementaciones administraban el plazo de cada consulta de recomendaciones e identificación de escenas. | Se unificó el manejo del tiempo de espera. Cancelar una fuente conserva las demás y descarta respuestas tardías. [Concurrencia](../test/discover_concurrency_test.dart) |

## Trabajo repetido y consumo de recursos

Las cifras describen ensayos locales y cargas controladas. No permiten deducir FPS, consumo de batería ni latencia de producción.

| Ensayo | Antes | Al pausar |
| --- | ---: | ---: |
| Widgets de imagen en el primer fotograma con 200 fondos y 390 píxeles de ancho | 76 | 3 |
| Notificaciones generales del reproductor ante 120 cambios de posición | 120 | 0, con 120 actualizaciones del reloj |
| Escrituras por 30 cambios consecutivos del libro de medallas, excluida la inicialización | 30 | 1 |
| Mediana de 32.000 lecturas de caché en memoria | 30,888 ms | 1,300 ms |
| Mediana de normalización de 25.000 títulos y variantes | 387,097 ms | 361,998 ms |
| Bloques repetidos de al menos 78 tokens consecutivos en Dart de `lib`, sin código generado | 20 | 4 |
| Tokens repetidos en dichos bloques | 2.528 | 400 |

- **Música.** [El controlador](../lib/controllers/music_controller.dart) actualiza el reloj, la barra y la vista previa de desplazamiento sin reconstruir la biblioteca por cada cambio de posición. [Pruebas](../test/music_library_discovery_test.dart).
- **Medallas y XP.** [El libro local](../lib/services/achievements/medal_book.dart) agrupa cambios pendientes y conserva los que llegan durante una escritura. [La sincronización](../lib/services/achievements/medal_sync.dart) reutiliza una lectura automática correcta durante menos de **15 segundos**, solo para la misma sesión, día local y zona horaria. La actualización manual sigue consultando el servidor. El límite permite que un cambio realizado en otro dispositivo tarde hasta ese intervalo en reflejarse al reabrir el perfil. [Pruebas](../test/medal_sync_test.dart).
- **Catálogo.** [La caché compartida](../lib/data/services/catalog_runtime_cache.dart) mantiene los límites, la caducidad y la separación por instancia de extensión. Se evitó copiar y barrer claves en cada lectura. Se alternaron ambas implementaciones en el mismo proceso con 12 entradas, 24.000 aciertos y 8.000 fallos por vuelta, cuatro rondas de calentamiento y nueve medidas. La normalización reutiliza expresiones regulares y conservó las claves de 247.210 títulos y alias distintos.
- **Extensiones.** Se retiró el puente JavaScriptCore desactivado. [QuickJS](../lib/data/services/extension_service.dart) mantiene la ejecución en serie y comunica los errores de actualización. [Prueba de integración local](../test/extension_dispatch_native_test.dart).
- **Vinculación.** AniList y TMDB comparten el [diálogo](../lib/views/dialogs/binding_search_dialog.dart). Al borrar una consulta se descartan respuestas anteriores. AniList aprovecha [`pageInfo.hasNextPage`](https://docs.anilist.co/guide/graphql/pagination) y TMDB puede avanzar si una página solo incluye personas.

## Verificación del primer avance

- El análisis inicial de `lib` y `test` dio **0 errores** y **149 advertencias** frente a 162 al inicio. Los cuatro errores de `tools` ya existían. La prueba de catálogo requiere su ubicación de CI y el proyecto independiente de red requiere `dio_http2_adapter`, ausente en la caché local.
- La pasada general con `flutter_tester` en Linux ejecutó 241 archivos, con **1.707 pruebas aprobadas, 170 omitidas y 0 fallidas**. Se utilizó un ejecutor local alternativo porque `flutter test` no pudo abrir su puerto. De las omitidas, 139 necesitaban sockets locales. La revisión automática rechazó ejecutar estas pruebas fuera del aislamiento.
- Después de esa pasada se añadieron los cambios de galería y cancelación. Pasaron **46** pruebas de fichas e imágenes y **70** de concurrencia, recomendaciones, identificación, lectores y extensiones. No se suman a la pasada general porque hay solapamiento. También pasaron las dos vistas de Store con sus recursos de `store/prepare.py` y la prueba de exportación sin modelos instalados.
- Pasaron 126 pruebas de Node, con una omitida por falta de PostgreSQL local, y 40 pruebas de Python. Se verificó la sintaxis de 15 extensiones. Las comprobaciones SQL de XP utilizaron PostgreSQL local mediante PGlite.
- El paquete de depuración de Flutter para Linux se compiló antes de los dos últimos cambios. Se usó Flutter 3.50.1. El repositorio fija 3.50.4 en [`.fvmrc`](../.fvmrc).

## Comprobaciones pendientes

1. Ejecutar la batería completa con la versión fijada de Flutter, red local habilitada y las bibliotecas nativas de CI. Repetir la compilación sobre la punta de esta rama. Confirmar la selección de archivos de escritorio por el aviso de `file_picker`.
2. Comprobar reproducción, apagado, subtítulos y vídeo musical con audio disponible. mpv se bloqueó también fuera de Eri con un vídeo local. Falta validar esas rutas en un equipo compatible.
3. Instalar las dependencias web y compilar en un entorno con acceso al registro de npm. Aquí falló la resolución de nombres. Medir la carga del vídeo de fondo de 7,6 MB y valorar una variante sin audio para las seis vistas que repiten su marcado. Las vistas se muestran por ruta.
4. Repetir la ejecución completa tras la segunda pasada. Los controles de episodios y las tarjetas de extensiones ya comparten su implementación en las variantes de interfaz.

### Comandos de verificación

Desde la raíz, con las dependencias del proyecto y los componentes nativos disponibles, ejecutar en un entorno de pruebas.

```sh
flutter pub get --enforce-lockfile
dart analyze lib test
flutter test --no-pub --concurrency=2 --reporter expanded
flutter build bundle --no-pub --debug --target-platform=linux-x64
python3 -m unittest discover -s store
python3 -m unittest discover -s scripts
```

Para comprobar los cambios de forma aislada se pueden ejecutar estos grupos.

```sh
flutter test --no-pub test/extension_repository_layout_test.dart test/episode_download_lookup_test.dart \
  test/home_activity_store_test.dart test/serial_task_queue_test.dart test/playback_resource_lifecycle_test.dart \
  test/taste_signal_service_test.dart test/taste_profile_builder_test.dart
flutter test --no-pub test/detail_gallery_test.dart test/public_artwork_request_test.dart \
  test/detail_scroll_lifecycle_test.dart test/detail_metadata_identity_test.dart \
  test/detail_experience_test.dart test/anime_detail_test.dart test/tmdb_format_test.dart
flutter test --no-pub test/discover_concurrency_test.dart test/home_recommendation_sources_test.dart \
  test/anime_scene_playback_test.dart test/reader_lifecycle_test.dart test/extension_dispatch_native_test.dart
```

La prueba de la extensión nativa necesita Linux, `app/lib/libisar.so` y `LIBQUICKJSC_TEST_PATH` apuntando a la biblioteca de QuickJS. La edición de Store prepara recursos distintos a los del paquete general.
