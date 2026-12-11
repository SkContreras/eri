# Contrato de extensiones para descargas

El botón de descarga usa la extensión del episodio y admite las extensiones
existentes que ya devuelven MP4 o HLS. No hace falta añadir un método o un campo
nuevo a todas las fuentes. La transferencia valida que la respuesta sea un
vídeo completo y que el formato permita reproducción local.

## Resultado de la extensión

Un resultado de `watch(id)` como este ya puede descargarse:

~~~json
{
  "type": "mp4",
  "url": "https://media.example.org/episode.mp4",
  "downloadAlternatives": [
    {
      "type": "hls",
      "url": "https://media.example.org/episode.m3u8"
    }
  ]
}
~~~

`downloadAllowed` es opcional: ausente o `null` conserva compatibilidad con
extensiones anteriores; `true` anuncia la capacidad; `false` desactiva la
descarga de ese medio. Los valores de otro tipo se tratan como `false`. El
serializador conserva la diferencia entre ausencia y negativa explícita.

Los proveedores pueden implementar `async downloadEpisode(id)` para devolver
un resultado separado. Cuando existe, tiene prioridad sobre `watch(id)`. Tanto
`null` como `false` indican que no hay descarga y no provocan una segunda llamada
a `watch`. Las alternativas deben corresponder al mismo capítulo, edición e
idioma; se admiten hasta ocho en `downloadAlternatives`.

## Selección y recuperación

Se intenta primero el medio de la fuente seleccionada. Si falla, se prueban sus
alternativas y servidores publicados en `X-Servers`, con límites de cantidad y
tiempo. Para resultados `browser` se reutiliza `PublicVideoResolver`, que lee
los enlaces MP4/HLS publicados en la página sin crear un Player ni un WebView.
Una página HTML no se guarda como si fuera un vídeo. Los resultados negativos
explícitos no disparan extracción ni recuperación de ese servidor.

Si la ficha tiene un catálogo unificado con equivalencias verificadas, también
pueden intentarse otras fuentes del mismo episodio y audio/edición compatibles,
respetando las preferencias de fuente. No se buscan títulos parecidos para
sustituir arbitrariamente un episodio. En HLS se elige la mejor variante
independiente anunciada por el manifiesto, o la de menor consumo en modo ahorro.
No se promete comparar la calidad visual de todas las extensiones de Internet.

Los formatos no implementados (DRM, HLS cifrado, emisiones en vivo, torrents y
masters que requieren pistas externas) siguen produciendo un estado no
compatible. La recuperación puede continuar con otro medio del mismo episodio.

Opcionalmente, `audioTrack` puede ser una URL de audio independiente M4A/MP4 y
`subtitles` una lista de pistas WebVTT. Si una pista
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

Al reintentar, la extensión vuelve a resolver el medio y su capacidad de
descarga; los servidores o URLs expirados no se guardan. Una versión diferente de la extensión
no recibe automáticamente localizadores persistidos para la versión anterior.

Las pruebas de regresión usan medios locales HTTP y HTTPS, incluyendo
certificados de prueba, rechazo explícito de una fuente, recuperación entre
servidores y reproducción sin red. La disponibilidad de servidores externos
debe verificarse por separado; una prueba local no demuestra que estén activos.

## Fuente de referencia incorporada

`extensions/eriopenanimation.js` ofrece Caminandes (tres episodios con licencias abiertas). Se instala a petición desde Descargas → Catálogo de animación libre. Es un catálogo de ejemplo independiente de las descargas de las demás extensiones. Intenta derivados MP4 de Wikimedia Commons y, para el episodio 3, una copia de Internet Archive; las URLs pueden dejar de estar disponibles.

Fuentes y atribución:

- https://commons.wikimedia.org/wiki/File:Caminandes-_Llama_Drama_-_Short_Movie.ogv — Pablo Vazquez, Beorn Leonard, Francesco Siddi; música y sonido Jan Morgenstern, CC BY 3.0.
- https://commons.wikimedia.org/wiki/File:Caminandes,_Gran_Dillama_-_Blender_Foundation.webm — Blender Foundation, CC BY-SA 3.0.
- https://commons.wikimedia.org/wiki/File:Caminandes_3_-_Llamigos_-_Blender_Animated_Short.webm — Blender Foundation, CC BY 3.0.
- https://archive.org/details/CaminandesLlamigos — copia MP4 del episodio 3.
- https://www.mediawiki.org/wiki/Extension:TimedMediaHandler/API — API pública de derivados.

Los tests Node utilizan respuestas de prueba; la disponibilidad de las URLs públicas depende del proveedor y debe comprobarse con la app conectada. El código no incluye copias de los vídeos.

### Disponibilidad pública

El workflow separado `verify-open-animation-live.yml` consulta los metadatos y
verifica una pequeña parte de cada MP4 público. Que un derivado aparezca en los
metadatos no garantiza que su URL siga respondiendo; una respuesta 404 o un fallo
del proveedor se informa por separado de los tests locales. Se excluyen las
variantes de vídeo sin audio. Esta comprobación no verifica la reproducción de
toda la película.
