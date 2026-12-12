# Motor de base de datos y almacenamiento local

## A. Medición reproducible

La referencia es [main en 50475d8](https://github.com/SkContreras/eri/commit/50475d89fd611384e7856a6385f5904f93fccc07). Las pruebas usan Linux x64, Flutter 3.50.1, el núcleo Isar incluido en el repositorio y directorios temporales. No abren el perfil del usuario. Para repetir la comparación, copia el mismo [programa de medición](../tools/storage/benchmark_test.dart) en ambas copias y ejecuta en cada una

```sh
flutter pub get
flutter test --no-pub --reporter expanded tools/storage/benchmark_test.dart
```

Se alternaron tres ejecuciones por versión. Cada operación se calentó cinco veces y se midió otras 50. La tabla usa la mediana de las tres p50 y la mediana de las tres p95, en microsegundos. El conjunto contiene 12 000 favoritos, 12 000 historiales, 3 000 fichas de unos 2 KiB y 500 respuestas. El perfil de reproducción tiene 120 series y 24 episodios por serie. Los tiempos incluyen las esperas de Flutter Test en una máquina compartida. La prueba usa datos sintéticos y cachés calientes. No mide el arranque en frío, la RAM del proceso ni la velocidad de un SSD concreto.

| Operación | p50 anterior | p50 nueva | p95 anterior | p95 nueva |
| --- | ---: | ---: | ---: | ---: |
| Leer 20 favoritos por tipo | 1 319 | 651 | 2 100 | 898 |
| Leer 60 fichas recientes | 768 | 712 | 1 175 | 1 126 |
| Consultar un favorito | 671 | 514 | 922 | 703 |
| Leer 4 000 historiales por tipo | 2 743 | 2 718 | 3 795 | 4 160 |
| Leer 12 000 historiales | 7 415 | 7 302 | 10 878 | 8 820 |
| Actualizar una fila de historial | 427 | 818 | 585 | 1 105 |
| Insertar una respuesta con la caché llena | 621 | 528 | 1 089 | 730 |
| Guardar el progreso de un episodio | 6 051 | 797 | 11 153 | 1 530 |

Los 55 guardados agregaron 18 284 695 bytes en la referencia y 212 905 en la rama, un 98,8 % menos. Con la caché llena, la referencia expulsó la respuesta recién consultada en las tres ejecuciones. La nueva versión la conservó en las tres.

Los índices tienen un costo. El tamaño de Isar con índices pasó de 16 486 400 a 17 588 224 bytes, 1,05 MiB adicionales. La carga inicial de las 27 000 filas pasó de 126 a 184 ms en la mediana de tres muestras. La comprobación de identidad dentro de la transacción añadió 391 microsegundos a la mediana de una actualización individual de historial. El tiempo de lectura del historial completo varió poco.

El contador de bytes mide el crecimiento del archivo Hive durante los 55 guardados posteriores a la conversión inicial. Solo se desactiva la compactación de esa caja en la medición. Los bytes escritos por el sistema de archivos y el espacio que ocupa el perfil tras compactar pueden diferir.

## B. Consultas e índices

- La biblioteca usa los índices por fecha y por tipo y fecha. Las fichas recientes usan la fecha de actualización. Isar recorre el índice en orden descendente y aplica los límites de 20 y 60 sin ordenar todas las filas en memoria.
- Inicio conserva el historial completo para las recomendaciones. Una prueba preliminar con otro índice para recorrer las 12 000 filas tardó más y ocupó más espacio. Se retiró. Las búsquedas puntuales siguen usando el índice de fuente y URL. El estado de reproducción se consulta por título y episodio. Las descargas ya cuentan con índices por identificador y alias.
- Sin progreso guardado, Inicio omite la consulta de fichas. Con progreso, solo analiza el JSON de las fichas que tienen una coincidencia. Una ficha dañada puede recuperarse a partir de un duplicado válido.
- La existencia de un favorito se consulta sin cargar la ficha. Al alternarlo se usa el recuento de filas borradas en la propia transacción.

## C. Trabajo en segundo plano y escrituras agrupadas

- Una instalación nueva identifica el perfil antes de que Isar cree el archivo. Los 46 valores iniciales de configuración se guardan en una llamada a `putAll`. Si ya existen, no se reescriben.
- La conversión de v1 a v2 se ejecuta en un isolate. Recorre cada colección en lotes de 64 filas por ID y conserva un mapa de equivalencias de enteros. Los dos conjuntos de cambios y el marcador de revisión comparten una transacción.
- Se prepara el JSON antes del bloqueo de escritura. Las fichas con 256 episodios o más, los lotes grandes de TMDB y los manifiestos grandes de descargas se procesan en un isolate. El umbral de texto es 131 072 unidades UTF-16. Al restaurar descargas se evita enumerar todo el directorio para comprobar si hay un único archivo parcial.

## D. Cachés que se pueden eliminar

| Recurso | Política | Alcance |
| --- | --- | --- |
| Respuestas remotas | 500 entradas, 12 MiB de contenido UTF-8 y 512 KiB por entrada. Vencimiento según el proveedor. | Una lectura válida mueve la entrada al final de la cola sin cambiar su vencimiento. Al reabrir se reconstruye el orden desde las fechas de guardado. Las claves obsoletas se eliminan por lote. |
| Imágenes remotas | 2 000 archivos, 192 MiB y hasta 30 días sin uso. | Solo archivos propios con nombre `image-request-v2-` y 64 dígitos hexadecimales en la carpeta temporal de extended_image. Se excluyen enlaces, subcarpetas, vídeos y archivos desconocidos. |

La caché de imágenes se revisa en segundo plano tras el arranque y, si hay solicitudes, aproximadamente una vez por minuto. El límite es periódico y puede superarse entre revisiones. Se combina la actividad reciente en memoria con las fechas de acceso y modificación del sistema. Si el sistema no actualiza la fecha de acceso, el orden tras reiniciar es aproximado. Los límites de respuestas son lógicos. Hive puede conservar espacio hasta la compactación.

## E. Integridad y recuperación

Las escrituras de historial y fichas resuelven los ID de la misma fuente y URL dentro de la transacción. Se actualiza el menor ID y se conservan duplicados antiguos. Los ajustes de una extensión se registran y actualizan bajo el mismo bloqueo. Una interrupción después de convertir las referencias de TMDB y antes de actualizar Hive se reconoce por el marcador en Isar.

Una descarga conserva el registro de cola y el manifiesto verificado previo a la publicación. Se evitan las escrituras intermedias que al reabrir se transformarían igualmente en una pausa. El registro principal válido tiene preferencia. Si está incompleto se acepta el temporal únicamente tras comprobar formato, ID y manifiesto. La apertura mantiene la verificación del contenido.

## F. Progreso incremental

Una colección pequeña conserva el formato anterior. Desde 16 entradas de título o entrega, el siguiente guardado copia cada grupo a su propia fila de Hive y publica al final un índice ordenado. Las siguientes escrituras solo copian los grupos editados y el índice. Se retiran las filas desplazadas después de publicar. Al arrancar se recupera el espacio de filas huérfanas. Un índice dañado bloquea las escrituras de progreso y la limpieza de esas filas para evitar reemplazar datos recuperables.

La conversión es local y automática. Las versiones anteriores esperan un mapa único y pueden ignorar o sobrescribir el progreso dividido. Si se prueba una versión anterior, usar una copia del perfil hecha con la aplicación cerrada antes de la conversión.

## Pruebas y referencias

```sh
flutter test --no-pub test/data_storage_performance_test.dart test/storage_budget_test.dart test/episode_downloads_test.dart test/home_playback_history_test.dart
```

Las pruebas verifican límites, vencimiento, reapertura, escrituras simultáneas, retroceso completo tras un fallo en el segundo lote y reintento con ID locales que coinciden con otros ID remotos. Se abrió además una base de prueba creada con la versión de referencia que tenía 3 000 favoritos, 3 000 fichas y un historial. Se verificaron duplicados, orden y posición guardada. Queda medir el rendimiento en perfiles reales de Linux y Windows.

- [Consultas e índices de Isar](https://isar.dev/queries.html)
- [Transacciones de Isar](https://isar.dev/transactions.html)
- [Trabajo de Isar en otros isolates](https://isar.dev/recipes/multi_isolate.html)
- [Escrituras agrupadas de Hive](https://pub.dev/documentation/hive/latest/hive/BoxBase/putAll.html)
- [Orden de inserción en LinkedHashMap](https://api.dart.dev/dart-collection/LinkedHashMap-class.html)
