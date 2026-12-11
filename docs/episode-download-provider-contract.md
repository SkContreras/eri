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
