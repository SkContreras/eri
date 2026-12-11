# Contrato de extensiones para descargas

La función de descarga no convierte automáticamente una URL reproducible en
un permiso para hacer una copia offline. Las extensiones existentes siguen
funcionando para reproducción y solo podrán ofrecer descargas cuando exista
autorización del titular/proveedor.

## Oferta de descarga autorizada

Para un episodio cuyo archivo completo (incluidas las pistas anunciadas) esté
autorizado para descarga, el resultado de watch puede incluir:

~~~json
{
  "type": "mp4",
  "url": "https://media.example.org/my-authorized-video.mp4",
  "downloadAllowed": true,
  "downloadAlternatives": [
    {
      "type": "hls",
      "url": "https://media.example.org/my-authorized-vod.m3u8",
      "downloadAllowed": true
    }
  ]
}
~~~

Los proveedores pueden implementar `async downloadEpisode(id)` para devolver una oferta de descarga separada de `watch(id)`. Cuando existe ese método, el runtime lo prefiere y un resultado `null` indica que no hay descarga; nunca vuelve a `watch` para saltarse esa decisión. Las extensiones sin ese método conservan el contrato de `watch()` con permiso explícito.

El ejemplo usa un dominio ficticio. No activa el permiso en ninguna fuente
existente. Las alternativas deben corresponder exactamente al mismo capítulo,
edición e idioma. La app no interpreta X-Servers, embeds ni resultados de
extracción web como permisos de descarga. DRM, claves de cifrado y formatos
no soportados se rechazan de forma explícita.

Opcionalmente, audioTrack puede ser una URL autorizada de audio independiente
M4A/MP4 y subtitles una lista de pistas WebVTT autorizadas. Si una pista
requerida no puede guardarse, el candidato falla en lugar de reproducir una
versión incompleta. Las cabeceras con credenciales solo se envían explícitamente
al origen HTTPS del medio; las cookies por defecto de la extensión no se
propagan a servidores externos.

## Recuperación de descargas

En el objeto de episodio devuelto por detail, una extensión puede declarar
downloadLocatorStable: true **solo** si url es un identificador público
estable, sin secretos, que se puede volver a pasar a watch para resolver el
mismo capítulo y permiso. Se rechazan query, fragmentos, credenciales y URLs
directas de archivos de medios. Las referencias no marcadas no se escriben en
el registro de reintentos.

Al reintentar, la extensión debe volver a confirmar downloadAllowed; los
servidores o URLs expirados no se guardan. Una versión diferente de la extensión
no recibe automáticamente localizadores persistidos para la versión anterior.

La prueba de regresión usa exclusivamente medios de ejemplo locales y no
presupone autorización de proveedores comerciales.

## Fuente de referencia incorporada

`extensions/eriopenanimation.js` ofrece Caminandes (tres episodios con licencias abiertas). Se instala a petición desde Descargas → Episodios con descarga disponible. Resuelve únicamente derivados MP4 de tres archivos revisados de Wikimedia Commons y, para el episodio 3, la copia publicada en Internet Archive. No usa extracción de reproductores ni convierte permisos de otras extensiones.

Fuentes y atribución:

- https://commons.wikimedia.org/wiki/File:Caminandes-_Llama_Drama_-_Short_Movie.ogv — Pablo Vazquez, Beorn Leonard, Francesco Siddi; música y sonido Jan Morgenstern, CC BY 3.0.
- https://commons.wikimedia.org/wiki/File:Caminandes,_Gran_Dillama_-_Blender_Foundation.webm — Blender Foundation, CC BY-SA 3.0.
- https://commons.wikimedia.org/wiki/File:Caminandes_3_-_Llamigos_-_Blender_Animated_Short.webm — Blender Foundation, CC BY 3.0.
- https://archive.org/details/CaminandesLlamigos — copia MP4 del episodio 3.
- https://www.mediawiki.org/wiki/Extension:TimedMediaHandler/API — API pública de derivados.

Los tests Node utilizan respuestas de prueba; la disponibilidad de las URLs públicas depende del proveedor y debe comprobarse con la app conectada. El código no incluye copias de los vídeos.

### Disponibilidad pública

Las tres páginas de Commons registran una conversión 360p QuickTime/MPEG-4 completada. Si la API de metadatos falla, la fuente ofrece únicamente el correspondiente archivo público fijo con ese nombre, y el espejo confirmado de Llamigos. Se excluyen las variantes de vídeo sin audio. El workflow separado `verify-open-animation-live.yml` consulta los metadatos y verifica una pequeña parte de cada MP4 público; un fallo de conexión o del proveedor se informa por separado de los tests locales. Esta comprobación no verifica la reproducción de toda la película.
