# Descarga de episodios y biblioteca sin conexión

Estado: implementación revisada tras auditoría; consultar CI del último commit antes de fusionar. Rama `feat/episode-downloads`.
Base revisada: `8651be6bb57c26df4397b1ac443f57ae6e5e675e` de main.

## Implementación incorporada

Motor HTTP MP4 y HLS VOD de una sola variante independiente sin cifrado; WebVTT externos; cola de dos tareas; índice JSON versionado por episodio, archivos temporales, verificación SHA-256, selección compatible y reproductor local. UI de descarga en la ficha y biblioteca con filtros, pausa, cancelación, reintento, eliminación, tamaño, progreso local y carpeta configurable cuando la biblioteca está vacía. Se usa JSON por entrada en vez de Hive para evitar una migración de base de datos y mantener índice y archivos dentro del mismo volumen.

**Contrato de proveedor:** `watch()` debe devolver `downloadAllowed: true` únicamente para medios autorizados. `downloadAlternatives` puede contener hasta ocho objetos de la misma forma, cada uno con su propia autorización explícita y audio equivalente. No se activó el permiso en extensiones existentes sin confirmar la autorización de los proveedores. El contrato está documentado en [episode-download-provider-contract.md](episode-download-provider-contract.md) y una prueba integra la selección y transferencia de alternativas autorizadas. No se usan resultados de extracción del navegador ni cabeceras internas `X-Servers` como permiso de descarga. Ejemplo de prueba (URL ficticia):

```json
{"type":"mp4","url":"https://example.org/authorized-video.mp4","downloadAllowed":true,"downloadAlternatives":[{"type":"hls","url":"https://example.org/authorized-vod.m3u8","downloadAllowed":true}]}
```

**Límites actuales:** MP4 puede conservar una parte durante la misma sesión y reanudarla únicamente si coinciden el destino exacto, ETag fuerte, Content-Range, longitud y SHA-256 local. Si falta una condición, reinicia sin mezclar bytes. HLS reinicia al reintentar. El cierre normal pausa la cola y conserva los parciales MP4 verificados mediante hashes. Las extensiones autorizadas pueden marcar un episodio con `downloadLocatorStable: true` cuando su identificador sea público, estable y sin credenciales ni query/fragmento: solo esos identificadores se conservan para reintentar desde la biblioteca tras el reinicio. Sin ese contrato se debe volver a abrir la ficha; nunca se almacenan las URLs firmadas de medios ni cabeceras. Una terminación abrupta puede descartar bytes no verificados. Se conserva una pista externa de audio ISO-BMFF (M4A/MP4) explícita, además de WebVTT. HLS con rendiciones externas dentro del master, byte ranges, cifrado, contenido en vivo, cortes canónicos y P2P siguen sin implementarse. La cuota de la biblioteca es 64 GiB, con reservas por tarea y comprobación de espacio libre en Linux/Windows cuando el sistema responde. No hay migración de una biblioteca no vacía. Las pruebas de protocolo usan fixtures locales. La comprobación nativa de escritorio genera con FFmpeg un clip sintético y su versión HLS, los descarga por un servidor de prueba local, cierra el servidor, abre de nuevo la biblioteca y verifica que libmpv avance en la reproducción con protocolos de red deshabilitados. Consultar el resultado de CI; no verifica fuentes comerciales ni la interfaz gráfica completa. No fusionar hasta completar las validaciones.

## Objetivo y alcance

Un clic sobre Descargar en un episodio de anime debe encolar la tarea sin abrir el
reproductor ni exigir que el usuario elija extensión o servidor. La app utilizará
únicamente medios cuya descarga esté autorizada. La interfaz será común a todos
los orígenes; la disponibilidad real depende del protocolo, permisos y capacidades
de cada proveedor. No se eluden DRM, autenticación, restricciones de descarga ni
otros controles de acceso. Un flujo que solo puede reproducirse en navegador no
se considera descargable por defecto.

Prioridad: Linux y Windows x64 (ediciones documentadas en README); mantener la
compilación Android y no introducir código nativo o dependencias adicionales
hasta verificar su compatibilidad. Manga y novelas quedan fuera de esta primera
iteración de video.

## Hallazgos del código existente

- `lib/models/extension.dart`: ExtensionBangumiWatch distingue hls, mp4,
  torrent y browser; incluye headers, audioTrack, subtitles y publicStreams.
  No existe un contrato explícito de permiso/capacidad de descarga. Incorporar
  un contrato opt-in de medios autorizados, sin inferir permiso de que sean
  reproducibles. Mantener compatibilidad de extensiones existentes.
- `lib/data/services/extension_service.dart`: watch() ejecuta la extensión y
  normaliza sus resultados. No duplicar el runtime QuickJS.
- `lib/data/services/unified_playback_selection.dart`: PreparedEpisode,
  candidatesFor(), choose() y prepare() ya respetan SourcePreference y edición.
  La inspección HLS actual lee solo el manifiesto master y tiene límites;
  no convierte una emisión en un archivo local.
- `lib/controllers/watch/video_controller.dart`: _resolveServer(),
  _openEpisodeServers(), _mediaHeaders() y publicStreams forman parte de la
  recuperación de reproducción. Extraer únicamente la lógica de selección
  reutilizable a un servicio independiente, manteniendo intactos los
  criterios de acceso. No crear un Player ni abrir páginas al descargar.
- `lib/controllers/detail_controller.dart`: playUnified(), goWatch() y
  _playTimeline() coordinan episodios canónicos, recuperación y cortes.
  Los destinos segmentados pueden representar episodios distintos a un único
  video físico; no descargar el video completo como si fuera el episodio
  canónico. Aplazar esos destinos hasta implementar y probar sus límites.
- `lib/views/widgets/detail/anime_detail_view.dart`: _EpisodeCard y
  _UnifiedEpisodeSliver son los puntos para los botones de anime. Añadir
  también el estado de descarga al listado original
  (`detail_episodes.dart`). El botón de descarga no debe activar onTap.
- `lib/views/pages/main_page.dart` y `lib/router/router.dart`: añadir
  Descargas a la barra lateral y una ruta /downloads. Actualizar conjuntamente
  índices, selección y rutas de escritorio; mantener Android consistente.
- `lib/views/pages/watch/watch_page.dart` exige un runtime de extensión.
  La reproducción local necesita una entrada propia que no dependa de la red,
  de una extensión instalada ni de la resolución del episodio. Reusar
  media_kit y los controles de reproducción cuando sea seguro.
- `lib/utils/jiruhub_storage.dart` ya inicializa Hive en el perfil de ERI.
  Guardar un índice de descargas separado y versionado; no mezclar videos con
  caché de descubrimiento ni con la base offline de identidad de anime
  (`offline_anime_index.dart`, que contiene metadatos, no episodios).
- `pubspec.yaml` ya incluye Dio, Hive, path, path_provider, crypto y media_kit.
  La primera fase de MP4 autorizado puede utilizar esas dependencias.

## Experiencia de usuario

Ficha de anime: acción con icono download y etiqueta accesible Descargar por
episodio. Un toque crea la tarea. Estados visibles: en cola, resolviendo,
descargando (porcentaje si se conoce el total; bytes si no), pausado, verificando,
completado, error, no disponible. Pulsar nuevamente no duplica el trabajo.
El menú contextual permite cancelar, reintentar, eliminar y abrir Descargas.
Preferencia global de calidad automática; no presentar un selector obligatorio.

Descargas: biblioteca agrupada por anime, temporada y edición/idioma, con
portada local opcional, episodios, tamaño y estado. Filtros: Todos, En curso,
Completados, Errores. Acciones reproducir, pausar/cancelar, reintentar y eliminar
con confirmación. Mostrar espacio ocupado y carpeta elegida. La vista debe
funcionar sin red y sin la extensión original. Nunca mostrar un archivo
parcial como listo. No exponer URLs firmadas ni cabeceras al usuario o logs.

## Diseño propuesto (nombres nuevos, aún no existen)

1. EpisodeDownloadRequest: identidad canónica verificada (cuando exista),
   idioma/edición, título, temporada/ordinal y destinos compatibles. Para
   episodios sin identidad verificada, usar identidad opaca de origen, grupo y
   episodio. Dedupe no debe basarse solo en título o número.
2. DownloadResolver: recibe la solicitud y las capacidades explícitas de
   descarga de proveedores autorizados. Respeta fuentes habilitadas, modo
   manual, preferencias de audio/edición y el scheduler existente; fallback
   automático solo entre destinos compatibles. URLs/cabeceras en memoria,
   vigencia limitada, cancelar/resolver de nuevo ante expiración autorizada.
   No intentar un servidor que requiera mecanismos de acceso no soportados.
3. DownloadTransport: interfaz de transferencia con progreso/cancelación,
   errores tipados y resultado local. Implementaciones independientes por
   protocolo; inicialmente HTTP MP4 y después HLS VOD autorizado.
4. DownloadStore: Hive para índice local versionado (id, título, temporada,
   episodio, idioma, estado, bytes, ruta relativa, progreso, fechas). Sin
   tokens, cookies, URLs firmadas ni cabeceras persistentes. Directorio privado
   del perfil o carpeta seleccionada explícitamente; rutas seguras, no derivadas
   directamente de títulos o entradas del servidor. Conservar metadatos para
   navegar sin conexión. Validar existencia e integridad al restaurar.
5. DownloadManager: servicio de larga vida separado de las pantallas y de
   reproducción. Cola de concurrencia acotada (inicialmente dos), deduplicación,
   cancelación y recuperación. Descargar en archivo temporal en el mismo
   volumen; validar y publicar mediante renombrado, después registrar el estado
   completado. Recuperar interrupciones sin declarar éxito falso; si no se
   puede reanudar con seguridad, reiniciar el archivo parcial.
6. OfflinePlayer: abrir únicamente archivos registrados y verificados dentro
   del almacenamiento permitido; sin llamadas a la extensión, HLS remoto,
   metadatos, tracking remoto ni resolución de servidores. Guardar progreso
   local. Integrar con el historial canónico después de validar equivalencia.
   Los subtítulos/audio autorizados deben estar también disponibles localmente.

## Compatibilidad por protocolo

| Protocolo | Implementación prevista |
| --- | --- |
| MP4 HTTP(S) autorizado | Transferencia por streaming a disco; validar tipo/estructura, longitud y, si existe, checksum. Para reanudar, verificar soporte de rangos, ETag fuerte y Content-Range; de lo contrario reiniciar. |
| HLS VOD sin DRM autorizado | Descargar las pistas/segmentos permitidos y generar un paquete local reproducible o remux mediante un componente mantenido compatible con Linux/Windows. Validar fin de lista, dependencias de audio/subtítulos y que no queden referencias remotas. Aplazar HLS en vivo, cifrado y casos no soportados. |
| Torrent | Fase posterior, únicamente recursos autorizados y consentimiento explícito sobre tráfico P2P. No reutilizar una sesión temporal de reproducción como descarga persistente. |
| Browser / DRM / acceso no permitido | No intentar descargar automáticamente; mostrar motivo claro. Si existe otro origen compatible con autorización expresa, se puede probar ese origen. |

## Seguridad, recursos y fiabilidad

- Red limitada a URLs HTTP(S) autorizadas; validar destino y redirecciones,
  impedir accesos a servicios locales/privados no previstos, nunca reenviar
  credenciales a otros orígenes ni desactivar la validación TLS.
- No registrar URL con query sensible, cookies o tokens; eliminar temporales
  al cancelar o borrar. Evitar symlinks, traversal y rutas fuera de la carpeta.
- Límites de tamaño, tiempo, reintentos y concurrencia. Respetar preferencias
  de red, espacio libre y límites del proveedor. Detectar disco lleno.
- Pausa/reanudación y persistencia sobreviven al cierre cuando el protocolo lo
  permite; no prometer transferencias con la aplicación cerrada.
- El fallback conserva la edición y la identidad del episodio; nunca concatenar
  bytes procedentes de servidores diferentes sin verificar equivalencia.
- No alterar rankings de reproducción por fallos propios de descargas.

## Plan de implementación y criterios de aceptación

Fase 1: modelo/índice, transferencia MP4 autorizada, cola y pruebas con servidor
HTTP local de fixtures. Sin cambios en selección de reproducción.
Fase 2: botón de descarga integrado al detalle unificado y original, ruta
Descargas, almacenamiento persistente y reproducción local con red desconectada.
Fase 3: resolver de descargas común, fallback compatible, calidad automática,
HLS VOD autorizado (incluido audio y subtítulos) y pruebas de protocolos.
Fase 4: pausa/reanudación fiable, gestión de espacio, evaluación P2P autorizado,
pruebas de escritorio y regresión. No publicar hasta superar validaciones.

Pruebas mínimas:
- Una pulsación encola una sola tarea; doble pulsación no duplica.
- Fuente caída: fallback autorizado compatible; modo manual no cambia origen.
- No mezclar temporada, ordinal, edición ni audio. Destino segmentado no
  soportado: error claro, sin descargar el episodio incorrecto.
- MP4 completo/reanudado; interrupción, respuesta HTML, longitud truncada,
  403/404, expiración, cambio de ETag, disco lleno, cancelación y reinicio.
- HLS VOD con pistas múltiples, segmentos ausentes, referencias remotas,
  playlist no finalizada o cifrada: no marcar completado indebidamente.
- Reinicio de la app, pérdida del archivo, eliminación, y reproducción offline
  con extensión desinstalada. Reproducir no inicia peticiones de red.
- No filtrar credenciales en persistencia/logs; rechazar destinos no autorizados,
  traversal, redirecciones peligrosas y rutas ajenas al almacenamiento.
- Ejecutar flutter analyze, flutter test y flujos existentes de episodios,
  descubrimiento y compilación Windows/Linux; pruebas manuales de video local
  con media_kit en ambas plataformas.

Esta propuesta no afirma que todos los servidores sean descargables. La meta es
que la experiencia sea de un clic cuando haya un destino autorizado y
compatible, y un fallo comprensible cuando no lo haya.
