# Descarga de episodios y biblioteca sin conexión

Rama: `feat/episode-downloads`. El contrato actual de extensiones está en
[episode-download-provider-contract.md](episode-download-provider-contract.md).

## Comportamiento

El botón **Descargar episodio** en la ficha encola el episodio y muestra su
progreso. No requiere abrir el reproductor ni elegir manualmente un servidor.
La sección **Descargas** permite pausar, reintentar, cancelar, eliminar y abrir
los archivos locales. Los episodios en cola esperan sin barra animada. En una
descarga HLS, el porcentaje indica la proporción de fragmentos verificados
de la lista actual. Mientras se descargan los fragmentos, los MB solo incluyen
los que terminaron. Si al reiniciar falta el botón de reintento, vuelve a
elegir el episodio desde la ficha de la serie para obtener un nuevo enlace.
El catálogo de animación libre es un ejemplo opcional. Las demás extensiones
también pueden proporcionar descargas.

La selección sigue este orden:

1. Medio de la extensión seleccionada para el episodio.
2. Alternativas del mismo episodio y servidores que anuncia esa extensión.
3. Otras extensiones con equivalencias verificadas en el catálogo unificado,
   si las preferencias actuales permiten cambiar de fuente.

Los destinos deben corresponder al mismo capítulo y mantener audio y edición
compatibles. No se eligen episodios de otras series por semejanza de título.
Las fuentes desactivadas, retiradas o sustituidas durante la resolución dejan
de ser elegibles. Los destinos que representan cortes de un archivo más largo
requieren soporte de recorte y no se descargan como episodios completos.

## Extensiones y servidores

`ExtensionService.watchForDownload` prefiere `downloadEpisode(id)` cuando existe;
en extensiones anteriores usa `watch(id)`. Los resultados MP4/HLS sin un campo
`downloadAllowed` siguen siendo compatibles. Una negativa explícita (`false`)
se respeta; `downloadEpisode` que devuelve `null` o `false` no provoca una llamada
alternativa a `watch`.

`episode_download_source.dart` realiza la recuperación de manera progresiva:
solo consulta el siguiente servidor si el gestor sigue necesitando otro medio.
Admite `downloadAlternatives`, `publicStreams` y los servidores publicados en
`X-Servers`. Si recibe una página `browser`, reutiliza `PublicVideoResolver`
para buscar enlaces de vídeo mediante HTTP, sin crear un Player o un WebView.
Cada extensión tiene un presupuesto de resolución y un límite de servidores;
las llamadas se cancelan al detener la tarea o desaparecer la fuente.

El descargador usa la mejor variante HLS independiente anunciada por el master;
en modo ahorro de datos usa la de menor consumo. Esto no constituye una
comparación visual exhaustiva entre todas las extensiones. En un MP4 directo,
la calidad es la del archivo que devuelve la fuente.

Las descargas comparten un máximo de dos peticiones simultáneas por origen,
incluidas las redirecciones a un mismo CDN. En ahorro de datos cada tarea HLS
solicita un fragmento a la vez. Los fragmentos comparten la cuota de espacio
y conservan el orden de la lista aunque terminen en otro orden.

Ante HTTP 429 o 503, Eri respeta las indicaciones de `Retry-After` en segundos
o fecha HTTP. Si la espera supera 30 segundos, deja libre la tarea para
probar otra fuente o reintentar más tarde. Tras la espera limita temporalmente
ese origen a una petición a la vez durante 30 segundos. Ante esas respuestas
se permite como máximo un reintento HTTP. Las páginas web externas administran
sus propias conexiones.

Si la conexión se corta, vence el tiempo de espera o llega un fragmento
incompleto, la descarga HLS vuelve a pedir solo ese fragmento hasta dos
veces, tras 0,5 s y 1 s. El gestor libera el espacio de la escritura fallida
antes de repetirla. Pausar o cancelar interrumpe la espera. Los rechazos
HTTP, errores de formato, permisos y límites de disco quedan fuera de estos
reintentos. Si se agotan, el gestor sigue con las alternativas disponibles.

## Transporte y almacenamiento

- HTTP y HTTPS con validación de certificados, nombre del servidor y dirección
  de destino. El socket personalizado establece TLS antes de enviar HTTP.
- MP4 completo y HLS VOD sin cifrado, con segmentos MPEG-TS o fMP4 y manifiesto
  local. Las variantes en un CDN diferente conservan los controles de URL,
  dirección y cabeceras de cada recurso.
- `User-Agent`, `Referer` y `Origin` necesarios para el proveedor. En cambios
  de origen se reduce `Referer` al origen y no se trasladan cookies ni
  `Authorization` del servidor anterior.
- Pista externa M4A/MP4 y subtítulos WebVTT declarados por la fuente. Si una
  pista necesaria falla, se intenta el siguiente candidato.
- Dos tareas simultáneas, archivos temporales, validación de formato y tamaño,
  hashes SHA-256 y publicación de una descarga solo después de verificarla.
- Índice JSON por episodio y archivos en el mismo volumen. Cuota de 64 GiB,
  reservas por tarea y consulta del espacio libre en Linux/Windows cuando el
  sistema responde.
- Reproductor local con protocolos de red deshabilitados. Abrir una descarga
  comprueba los archivos y valida la lista HLS local. Durante la sesión se
  reutiliza el SHA-256 de cada archivo mientras conserve su tamaño y sus fechas
  de modificación y cambio. La posición se guarda por separado cuando avanza.

## Pausa y recuperación

MP4 puede reanudar un parcial únicamente cuando coinciden el destino exacto,
ETag fuerte, rango, longitud y hash local. Si faltan esas condiciones, se
reinicia sin mezclar archivos diferentes. Una respuesta 429 o 503 conserva
el rango solicitado al reintentar.

En HLS VOD, una pausa o un fallo de red permite conservar los fragmentos
completos de la última fuente intentada. Al reanudar se vuelve a consultar la
lista. Si coinciden la solicitud, la dirección efectiva y el contenido de la
lista, se comprueban el tamaño y el SHA-256 de cada fragmento guardado. Eri
vuelve a solicitar solo los ausentes o dañados. Un cambio de fuente o de
lista descarta los fragmentos anteriores. Cancelar elimina el avance.

El cierre normal pausa la cola. Una extensión puede marcar
`downloadLocatorStable: true` si su identificador de episodio es público y
estable, sin credenciales, query ni fragmento. Solo esos identificadores se
conservan para resolver otra vez después de reiniciar. Con las otras fuentes,
se vuelve a abrir la ficha para reintentar. No se escriben enlaces firmados ni
cabeceras en el registro persistente.

Si el cierre interrumpe la publicación de un episodio ya verificado, el gestor
recupera los archivos usando el registro guardado antes del cambio de nombre.
Un error de lectura conserva la copia local para poder volver a comprobarla.

La carpeta puede cambiarse cuando la biblioteca está vacía. Si la unidad guardada
está inaccesible, Descargas permite reintentar o elegir otra carpeta vacía. No hay migración
implementada de una biblioteca no vacía.

## Límites

Se intenta resolver cualquier extensión de anime que ofrezca un episodio, pero
la disponibilidad final depende del servidor. HTML sin enlace de vídeo público,
formatos no soportados, archivos caducados y fallos de red pueden terminar en
error o no disponible después de probar las alternativas.

No están implementados DRM, HLS cifrado, HLS con byte ranges, emisiones en vivo,
masters que necesitan rendiciones externas, torrents ni recortes de episodios.
Manga y novelas quedan fuera del gestor de vídeos.

## Validación

El workflow `verify-episode-downloads.yml` ejecuta las pruebas de protocolo,
HTTPS, cabeceras, runtime, reintentos HLS, pantalla de descargas y recuperación
de servidores en Linux y Windows, además del análisis de la integración.
Las pruebas usan servidores y medios locales reproducibles y no dependen de
la disponibilidad de sitios externos.
Las pruebas HTTPS requieren OpenSSL y generan certificados y claves temporales
que eliminan al terminar. No se conservan claves de prueba en el repositorio.

El workflow de compilación de escritorio también genera un clip con FFmpeg,
lo descarga como MP4/HLS, apaga el servidor y comprueba la reproducción nativa
con la red deshabilitada. Una prueba de protocolo no reemplaza esa comprobación
de decodificación ni una prueba manual de la interfaz.

`verify-open-animation-live.yml` comprueba por separado las URLs del catálogo
público de ejemplo. Su resultado informa sobre ese proveedor, no sobre la
compatibilidad general del gestor con otras extensiones.
