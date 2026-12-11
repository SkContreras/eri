# Fluidez y navegación en ERI para Linux

Se comparó [la rama de fluidez de episodios](https://github.com/SkContreras/eri/tree/50a09f1b4ca4d87d74ad17148e9adb552498a951) con [la interfaz nueva](https://github.com/SkContreras/eri/tree/abda610b8156e67bd91a766574a9e64164605a40). Los cambios están aislados en `codex/experiencia-streaming`. Las pruebas instrumentan una copia temporal. Los ejecutables se compilan directamente desde el commit de la aplicación.

[Comparar el código](https://github.com/SkContreras/eri/compare/50a09f1b4ca4d87d74ad17148e9adb552498a951...abda610b8156e67bd91a766574a9e64164605a40) · [Ejecución en modo perfil y pruebas](https://github.com/SkContreras/eri/actions/runs/48899289570) · [Compilaciones](https://github.com/SkContreras/eri/actions/runs/48899289459)

## Resultados con portadas de 800 × 1200

Las dos primeras columnas son procesos separados de la versión inicial. La última es la versión de entrega. Las cifras incluyen los doce cambios de pestaña, excepto cuando la fila indica otra ventana de medición.

| Medida | Base 1 | Base 2 | Nueva |
|---|---:|---:|---:|
| Primer fotograma rasterizado al volver, mediana de 9 cambios | 64,0 ms | 59,3 ms | 30,4 ms |
| Volver a Inicio, mediana de 3 cambios | 64,0 ms | 59,3 ms | 30,4 ms |
| Volver a Descubrir, mediana de 3 cambios | 80,1 ms | 81,1 ms | 61,9 ms |
| Volver a Biblioteca, mediana de 3 cambios | 18,1 ms | 17,6 ms | 26,1 ms |
| Rasterizado en los tres regresos a Biblioteca, p50 | 19,9 ms | 21,7 ms | 8,6 ms |
| Fotogramas de esos regresos con más de 16,67 ms de rasterizado | 49 de 56 | 49 de 53 | 2 de 33 |
| Primer acceso a Biblioteca | 933,8 ms | 1335,0 ms | 30,5 ms |
| Primer acceso a Descubrir | 1017,9 ms | 1076,9 ms | 506,1 ms |
| Construcción en el hilo de interfaz, p95 | 9,9 ms | 11,1 ms | 9,8 ms |
| Rasterizado, p50 | 35,7 ms | 39,7 ms | 16,5 ms |
| Rasterizado, p95 | 201,9 ms | 226,3 ms | 36,1 ms |
| Fotogramas que superaron 16,67 ms de rasterizado | 117 de 124 | 129 de 133 | 76 de 159 |
| Caché de imágenes, máximo de las muestras | 93,90 MiB | 93,90 MiB | 7,76 MiB |
| Memoria residente del proceso, máximo de las muestras | 619,5 MiB | 627,8 MiB | 468,6 MiB |
| Recreaciones de Inicio después del arranque | 4 | 4 | 0 |
| Nuevas ejecuciones del plan de recomendaciones | 4 | 4 | 0 |
| Consultas de Biblioteca | 4 | 4 | 1 |
| Creaciones de la página de búsqueda | 4 | 4 | 1 |
| Consultas a la caché de búsqueda | 12 | 12 | 3 |
| Llamadas de primera página a las tres fuentes | 3 | 3 | 3 |
| Peticiones HTTP de portadas al servidor local | 24 | 24 | 24 |
| Pintados de las franjas de NeonBackground | 0 | 0 | 0 |
| Eventos de tamaño y posición recibidos al redimensionar | 33 | 30 | 45 |
| Notificaciones de Hive por tamaño y posición | 33 | 30 | 2 |

**Biblioteca** tardó unos 8 ms más en devolver el primer fotograma al regresar. Durante esos tres regresos, el tiempo mediano de rasterizado por fotograma bajó de 19,9–21,7 a 8,6 ms. Se observaron dos fotogramas por encima de 16,67 ms frente a 49 en cada medición inicial. Son dos métricas distintas y las muestras de regreso son pequeñas. La primera visita también puede incluir trabajo pendiente de Inicio. El cambio de ese valor no puede atribuirse por completo a la carga de Biblioteca.

**Descubrir** aún presenta el retraso más visible. En la primera apertura se tardó 506,1 ms hasta el primer fotograma, de los que 489,5 ms corresponden al rasterizado de ese fotograma. En ese tiempo la traza contiene siete bloques `shader_compile` que suman 18,2 ms y 28 eventos `PipelineFull`. La compilación registrada solo explica una parte del retraso. En los tres regresos, los 18 fotogramas medidos tardaron más de 16,67 ms en rasterizarse. No se puede asegurar una presentación estable a 60 Hz con este entorno.

## Capturas

[Descargar las 32 capturas originales y las trazas](https://github.com/SkContreras/eri/actions/runs/48899289570/artifacts/16582751112). La carpeta `256` contiene la interfaz en español y la carpeta `800` la interfaz en inglés. Los prefijos `1280` y `760` identifican el ancho de la ventana. Se incluyen Inicio, Biblioteca, Descubrir, Identificar, Música, Descargas, Extensiones y Ajustes. Los títulos y las imágenes geométricas son datos locales de prueba.

## Qué cambió para quien usa la app

- Inicio, Biblioteca y Descubrir conservan la posición y el estado al cambiar de pestaña. Las vistas se crean en la primera visita. El aviso de presión de memoria permite liberar las inactivas. Abrir una ficha o una búsqueda específica mantiene el regreso a la vista anterior.
- El carrusel conserva sus comprobaciones de visibilidad. Se aplazan los reintentos de catálogo y la búsqueda de metadatos se interrumpe al ocultar la pestaña. El foco, las animaciones y los avisos emergentes se aíslan por pestaña.
- Cuando faltan recomendaciones, Inicio usa la ilustración local del proyecto y ofrece una acción acorde a las fuentes disponibles. La fila de títulos guardados reutiliza las tarjetas de Inicio. Las portadas de prueba con formas de colores corresponden a datos sintéticos.
- Biblioteca conserva el título separado de la portada y usa el decodificador de miniaturas existente. La consulta de detalles usa el índice de paquete y URL en lotes de hasta 64 elementos. Se mantiene la actualización manual de AniList y se respeta la vigencia de dos minutos en las automáticas sin ediciones pendientes.
- Un temporizador de 400 ms agrupa cambios de geometría. Solo se guardan campos modificados. Los eventos de Hive cuentan notificaciones por campo. Una operación por lotes puede generar dos eventos.
- El historial evita repetir dos consultas cuando la escritura de Isar ya provocó la actualización que estaba pendiente por Hive. Se conservan el formato del progreso y las reglas de reanudación.

## Cómo interpretar la medición

Se utilizó Ubuntu 24.04 en GitHub Actions, Flutter 3.50.1, `flutter run --profile -d linux --no-pub --devtools`, X11 virtual con Xvfb, renderizado de Mesa por software, Skia y el hilo de interfaz separado. La ventana inicial tenía 1280 × 720 y escala 1. La automatización se conectó al servicio de la máquina virtual de Dart que usa DevTools, activó los eventos de Dart, el motor y la recolección de basura, y guardó la traza original y los tiempos de Flutter.

Cada proceso usó un perfil nuevo con 24 favoritos en Isar, imágenes JPEG locales y tres fuentes simuladas. Tras 2,2 segundos de estabilización se hicieron cuatro ciclos de Biblioteca → Descubrir → Inicio mediante la misma función que utiliza la barra lateral. Se esperaron 1,4 segundos tras el primer cierre de fotograma y otros 250 ms entre cambios. Al final se solicitaron 20 cambios de tamaño espaciados 40 ms. Las capturas se tomaron después de detener la traza.

La primera visita y las tres vueltas siguientes se separan porque el calentamiento del motor afecta a los datos. El primer fotograma se mide desde la solicitud de navegación hasta `rasterFinish` del primer fotograma cuyo `buildStart` cae dentro del intervalo. Puede ser un indicador de carga. La medición no garantiza que las portadas estén listas ni que el monitor haya presentado la imagen. Los percentiles se calculan sobre los fotogramas individuales. El p95 usa el método de rango más próximo.

La caché corresponde a `ImageCache.currentSizeBytes` al final de cada intervalo. El RSS incluye al proceso completo. La cantidad de objetos `ui.Image` creados puede incluir varias referencias a los mismos píxeles. Las tres fuentes solo recibían una llamada cada una en la primera visita incluso en la versión anterior. Se ahorró trabajo de reconstrucción. El contador de las franjas del fondo mide únicamente `_Streaks.paint`, sin atribuirle el coste de todos los gradientes.

Los resultados describen esta carga sintética. El primer acceso a Descubrir sigue siendo sensible al coste de rasterizado. Conviene medir también una GPU física, un catálogo grande, permisos de red activos, una cuenta de AniList, tráileres reales, memoria tras uso prolongado y Android en dispositivo. Este ensayo no mide la cadencia de reproducción de episodios.

## Comprobación del paquete

El conjunto de Linux ejecutó dos pruebas específicas de navegación y geometría y 936 pruebas de regresión, incluidas las de reproducción local y cierre de libmpv. Se excluyó el generador visual `preview_discover_test.dart`. El análisis de los archivos Dart modificados respecto a la rama de vídeo dio 53 avisos informativos, sin errores ni advertencias. Entre los avisos están la migración de las importaciones de Material y recomendaciones de estilo.

Las compilaciones para Linux y Windows prueban el arranque y la conservación de un marcador del perfil después de actualizar. Es una comprobación en perfiles de prueba y no cubre todas las migraciones posibles. Los paquetes son de prueba y no se ha publicado una actualización en el canal estable.

### Probar la compilación de Linux

Con la aplicación cerrada, descomprime el ZIP de GitHub Actions y abre una terminal en la carpeta de extracción. Usa la misma cuenta y el mismo entorno de escritorio de tu instalación habitual. El instalador funciona sin `sudo`.

```sh
sha256sum -c sameeri-linux-update-kit.tar.gz.sha256 &&
tar -xzf sameeri-linux-update-kit.tar.gz &&
cd sameeri-update &&
bash install.sh bundle
```

## Evidencias

- [Base 1](https://github.com/SkContreras/eri/actions/runs/48895634895) · [CSV](datos/base.csv) · [Trazas y métricas](datos/base.zip)
- [Base 2](https://github.com/SkContreras/eri/actions/runs/48896392372) · [CSV](datos/repeticion.csv) · [Trazas y métricas](datos/repeticion.zip)
- [Nueva interfaz](https://github.com/SkContreras/eri/actions/runs/48899289570) · [CSV](datos/final.csv) · [Trazas y métricas](datos/final.zip) · [Capturas y ejecución completa](https://github.com/SkContreras/eri/actions/runs/48899289570/artifacts/16582751112)
- [938 pruebas aprobadas](https://github.com/SkContreras/eri/actions/runs/48899289570) · [Paquete Linux x64](https://github.com/SkContreras/eri/actions/runs/48899289459/artifacts/16582725975) · [Paquete Windows x64](https://github.com/SkContreras/eri/actions/runs/48899289459/artifacts/16581264637)

Los archivos ZIP de esta carpeta preservan las métricas y los eventos. Los adjuntos de Actions están sujetos a caducidad. Para reconstruir la tabla de intervalos con Python 3 se puede ejecutar lo siguiente desde esta carpeta.

```sh
python3 resumen.py datos/base.zip salida/base
python3 resumen.py datos/repeticion.zip salida/repeticion
python3 resumen.py datos/final.zip salida/final
```

Cada ZIP contiene `metrics.json` y `timeline.json.gz` por tamaño. Hay 26 marcas `ERI.*` por traza. La comparación temporal utiliza las imágenes de 800 × 1200 y el idioma inglés en los tres procesos. La serie de 256 × 384 sirve de control de memoria y la versión nueva la usa también para comprobar el español.

[Instrumentación](../../../tools/profile_tabs/instrument.py) · [Sonda Flutter](../../../tools/profile_tabs/probe.dart) · [Captura automática](../../../tools/profile_tabs/measure.py) · [Flujo de validación](../../../.github/workflows/profile-tabs.yml)
