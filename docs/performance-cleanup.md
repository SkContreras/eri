# Optimización de recursos y limpieza de código

Base de la revisión: `1e0182f85786a50136bfa71c7fe3e832c1b27d93`.
Rama: `codex/performance-cleanup`.

Los cambios reducen trabajo repetido, cancelan trabajo que ya no tiene consumidor
y aclaran la propiedad de recursos. Conservan las propiedades visuales de los
componentes existentes. No se atribuyen porcentajes de reducción de CPU/RAM ni
mejoras de FPS: esas métricas requieren perfilar la aplicación en dispositivos.

## Cambios aplicados

| Área | Cambio | Comportamiento conservado |
|---|---|---|
| Recomendaciones de Inicio | Ámbitos de cancelación por fase y petición. Los timeouts cancelan HTTP y evitan ejecutar trabajos obsoletos en la cola JS. | Presupuestos, orden de fuentes y cola serial por runtime. |
| Extensiones | Se reutiliza el texto del script ya leído; I/O de carga asíncrono; cierre explícito si falla la inicialización. | Scripts, metadatos, motor y protocolo del bridge. |
| Runtime JS | Adaptador Dart que posee los timers y respuestas del bridge; cancela polling al terminar una promesa y bloquea la entrada a una VM cerrada. | Resultados, errores y temporizadores de extensiones activas. No modifica código nativo de QuickJS. |
| Base de datos | Consultas de igualdad mediante índices existentes. La selección de historial conserva el menor ID cuando hay duplicados. | Esquema, registros, orden y significado de los IDs locales; sin migración. |
| Fuentes conocidas | Una sola instantánea del mapa, validación equivalente y salida al encontrar los mismos primeros 12 resultados. | Orden, versiones, conflictos y normalización de claves. |
| Índice offline | Las consultas simultáneas al mismo fragmento comparten su Future. | Caché LRU de seis fragmentos e independencia entre versiones del índice. |
| Temporadas | Resolución diferida una sola vez por fuente, agrupada por grupo de episodios. | Numeración, temporadas, idiomas, especiales y asociaciones existentes. |
| Favoritos | Future estable entre reconstrucciones; invalidación por cambios reales de Isar, tipo y bindings. | Altas/bajas inmediatas, agrupamiento, tarjetas y navegación. |
| AniList | Futures estables, cancelación por cierre/sesión y recarga tras una edición confirmada. | Identidad de cuenta, reintento, listas y distribución. |
| Colecciones AniList | SliverGrid en escritorio para construir tarjetas según el viewport. | Márgenes 30/20, separaciones 16, proporción 0,6 y acciones de tarjetas. |
| Búsquedas de vinculación | Controlador común con cancelación, una página en curso y descarte de respuestas de búsquedas anteriores. | Árbol de widgets de ambos diálogos, avisos y animación de EasyRefresh. |
| Controles de vídeo | Ocultado de una sola ejecución y notificaciones solo cuando cambia la visibilidad; slider desktop reactivo independiente. | Tres segundos de inactividad, arrastre y subtítulos. |
| DLNA/Cast | Una consulta de estado en vuelo; generaciones y comandos serializados; suscripción de descubrimiento liberada. | Frecuencia normal de actualización y controles. La limpieza de red no retrasa el cierre nativo del reproductor. |
| Torrents | Descarga cancelable, temporales propios, lectura asíncrona, registro con timeout real y referencias por infoHash. | Servidor compartido y entradas preexistentes. |
| Mensajes | Temporizador cancelable y limpieza de pendientes/widget actual al cerrar. | Mensajes y duración mientras existe la pantalla. |
| Hero | Invalidaciones de geometría agrupadas al terminar el frame; watchdog solo con superficie nativa. | Criterios de visibilidad, histéresis, pausas, layout y ruta YouTube. |
| Detalle y lector | Listeners de scroll liberados, reconstrucción según opacidad efectiva y FocusNode persistente con dispose. | Curvas de opacidad, estilos, tamaños y navegación por teclado. |
| Logs | Escritura asíncrona, serial y agrupada; flush antes de exportar y al recibir eventos de salida/pausa. | Formato, ruta y criterio de rotación de 10 MiB. |
| Web | Componente compartido de instalación; temporizador de copia liberado; perfil GitHub compartido con caché de 60 segundos. | HTML inicial, clases, vídeo, iconos, textos y animaciones. |
| Limpieza | Retirada de tema alternativo, ramas legacy no YouTube, helpers sin consumidores y dependencias `screenshot`/`flutter_hls_parser`. | Tema activo y funcionalidades en uso. El resto de versiones del lockfile permanece igual. |

## Límites deliberados

- La cola JS sigue siendo serial. Cancelar HTTP y omitir jobs pendientes no
  convierte una operación nativa en paralela ni interrumpe arbitrariamente su VM.
- La cola de logs tiene un límite de 1 MiB. Si el productor supera al disco, se
  conservan los registros completos más recientes y se añade un aviso con el
  número omitido. La salida forzada del proceso puede impedir el último flush.
- Los torrents solo se eliminan cuando el inventario previo demuestra que los
  creó esta aplicación y ya no existe otro propietario local. Un inventario
  desconocido impide el borrado automático. La API del servidor no ofrece una
  operación atómica de propiedad entre aplicaciones distintas.
- Los ajustes de decodificación, las esperas de seguridad del cierre nativo,
  los efectos visuales y la reutilización experimental del host se conservan.
  Cambiarlos requiere validación de imagen y estabilidad por plataforma.
- `app/`, archivos generados de modelos y plugins nativos necesarios permanecen
  disponibles para los métodos de distribución y funciones existentes.

## Validación realizada

Entorno: Flutter **3.50.1**, Dart **3.14.0**, Linux.

| Comprobación | Resultado |
|---|---|
| Batería Flutter, incluida integración QuickJS nativa | **408 pruebas aprobadas**, sin fallos ni omisiones |
| Análisis de los 56 archivos Dart modificados o nuevos | **0 errores**; permanecen avisos de inferencia, estilo y deprecación |
| Puente JavaScript de previews | **13 pruebas aprobadas** |
| Contratos de metadatos/extensiones | Aprobados |
| Caché de perfil web | **3 pruebas aprobadas** |
| TypeScript + Vite (`npm run build`) | Aprobado |
| ESLint (`npm run lint`) | Aprobado |
| Comparación del HTML inicial de Linux, Windows, Developers y perfil Home | Idéntico al commit base |
| Regresión de colección AniList con 1.000 elementos | Menos de 60 tarjetas construidas en el viewport de prueba; geometría conservada |
| Regresiones de favoritos | Altas/bajas con Isar real, cambio de tipo, bindings, caché y limpieza aprobados |
| `git diff --check` | Sin errores |

El análisis global se contrastó contra la base: pasó de **104 a 67 errores de
tipado**, sin errores nuevos. Los 67 restantes están en 24 archivos fuera de los
cambios de esta optimización. No se desactivaron las reglas del analizador.

La prueba de exportación `preview_discover_test.dart` requiere las imágenes de
su fixture y `RUNNER_TEMP`; se activa con `ERI_DISCOVER_PREVIEW=1` después de
ejecutar `python3 test/preview_covers.py`. Sin ese indicador se omite en la
batería normal; con él, cualquier fixture ausente sigue siendo un error.
El workflow de vistas previas lo activa expresamente. Sí se ejecutaron las pruebas de geometría, estilos, efectos, tamaños
adaptativos y comportamiento de Descubrir, Hero y YouTube.

No se realizaron mediciones de FPS/RAM/CPU ni una sesión interactiva de vídeo en
Windows o Android. Antes de distribuir un binario, conviene comprobar reproducción,
seek, subtítulos, DLNA y cambios de episodio en las plataformas destino.

## Reproducir

Usar la versión de Flutter de `.fvmrc`. El modo CI evita la detección opcional del
entorno mediante metadatos; analytics queda desactivado.

```bash
export CI=true
export FLUTTER_SUPPRESS_ANALYTICS=true
flutter pub get
tools/build_quickjs_test_library.sh
export LIBQUICKJSC_TEST_PATH="$PWD/build/quickjs-native-test/libquickjs_c_bridge_plugin.so"
mapfile -t suites < <(find test -maxdepth 1 -name '*_test.dart' ! -name 'preview_discover_test.dart' | sort)
flutter test --no-pub --reporter expanded "${suites[@]}"
node --test tools/youtube_preview_probe/bridge.test.cjs
node test/verify_discover_ext.cjs
```

El helper nativo requiere Python 3, GCC y G++ en Linux; resuelve el paquete exacto
desde `.dart_tool/package_config.json` y compila sus fuentes sin modificarlas.
Las cinco pruebas nativas se omiten expresamente si no se proporciona la
biblioteca. El workflow de esta rama la compila para ejecutarlas.

En `Web/`:

```bash
npm ci --ignore-scripts
npm run lint
npm run build
node --test test/developer-profile.test.mjs
```

`.github/workflows/verify-performance.yml` ejecuta estas verificaciones y el
análisis dirigido. El análisis global sigue disponible con
`flutter analyze --no-pub --no-fatal-infos --no-fatal-warnings lib test` y conserva
la deuda de tipado descrita arriba.
