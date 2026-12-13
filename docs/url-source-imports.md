# Agregar fuentes mediante una URL

En la edición de **GitHub**, abre **Extensiones → Agregar fuente** con el botón **+**. Pega una dirección o elige un ejemplo de Caminandes, TioAnime o MangaDex. La aplicación muestra la plantilla detectada antes de contactar al sitio. Puedes añadir un nombre y confirmar la instalación. Al cancelar, una respuesta tardía se descarta. Si hay un error puedes reintentar sin perder lo escrito.

Por ejemplo, al pegar `tioanime.com`, una ficha del mismo dominio o el enlace a `extensions/tioanime.js` en la rama `main` de este repositorio, la aplicación usa el adaptador que ya incluye. Si dejas el nombre en blanco, el archivo instalado coincide byte por byte con la copia incluida y conserva el identificador `tioanime`. El catálogo debe responder con elementos válidos para completar la operación.

La [edición para Store](microsoft-store.md) tiene otro flujo. **Agregar fuente** reconoce únicamente las tres obras documentadas de Caminandes y guarda vídeos verificados.

## Detección

El [registro de plantillas](../lib/utils/url_source_template.dart) controla tanto la vista previa como la creación del JS. Reconoce los dominios registrados de TioAnime, AnimeAV1, JKAnime, AnimeYT, AnimeX, AnimeFenix, Katanime, MangaDex y TioHentai. También identifica los tres originales de Caminandes. Se incluyen las variantes `www` del dominio principal y los enlaces internos con parámetros. AnimeYT mantiene el identificador del importador anterior.

Para los adaptadores del registro se aceptan las rutas exactas de GitHub `github.com/SkContreras/eri/blob/main/extensions/…` y `raw.githubusercontent.com/SkContreras/eri/main/extensions/…`. El importador utiliza la plantilla de la aplicación instalada incluso si la versión remota cambia. Los archivos externos `.js` se rechazan en este flujo. El botón de código mantiene la importación manual independiente. Revisa el origen y el contenido antes de instalar código de terceros.

Los enlaces directos MP4 y HLS conservan su dirección y generan una entrada reproducible. No se descarga el video para registrarlo.

Para otros sitios públicos, la [plantilla HTML y JSON-LD](../assets/js/url_source_adapter.js) usa la dirección y el nombre como datos para generar un JS local. Intenta extraer tarjetas, listas `ItemList`, títulos, portadas, sinopsis y enlaces de episodios. Detecta vídeo HTML5 y reproductores publicados en la página. Solo sigue búsquedas GET y páginas siguientes que el sitio anuncie. Cuando no hay búsqueda, filtra hasta cuatro páginas de catálogo.

Una página con únicamente metadatos de portada, el logo del sitio o enlaces de navegación no se convierte en una ficha de anime. Un catálogo vacío, una respuesta ilegible, un tiempo agotado o una denegación de acceso se muestran como errores de importación.

## Límites

El lector genérico no puede interpretar todos los sitios. Las páginas que requieren ejecutar JavaScript propio, iniciar sesión o completar una verificación pueden necesitar un adaptador específico o abrirse en el navegador. No se ejecutan scripts descargados ni se eluden restricciones del sitio.

El lector genérico usa peticiones públicas independientes de las cookies de la aplicación. Comprueba destinos y redirecciones, limita cada respuesta a 2 MiB y aplica cancelación y tiempos máximos. Admite pasar de HTTP a HTTPS en el mismo host y puertos estándar. Si una redirección cambia la ruta base del documento, pega la URL final publicada por el sitio.

La extracción se limita a cuatro páginas, 100 tarjetas por página y 300 episodios por ficha. Son límites de trabajo del lector genérico, no una afirmación de compatibilidad universal.

## Fuentes guardadas anteriormente

Tras una importación de catálogo satisfactoria, los antiguos placeholders de la página principal generados por ERI pueden sustituirse por el adaptador verificado. Solo se retiran scripts que coinciden exactamente con el generador anterior y que no cambiaron durante la comprobación. Se conservan las fuentes editadas, los enlaces individuales, las páginas con parámetros y los servicios de otros puertos.

Cuando el archivo existente es distinto, el diálogo solicita confirmación para reemplazarlo. El instalador comprueba de nuevo la huella del archivo antes de sustituirlo. Si lo has editado durante la comprobación, se cancela el cambio. Se prepara un archivo temporal y se restauran las preferencias de activación si la instalación falla.

## Validación

Las pruebas de Flutter cubren normalización, selección de adaptadores, catálogos vacíos, nombres y URLs tratados como datos, identidad estable, cancelación, instalación, actualización y migración. Las pruebas del diálogo comprueban errores, reintentos y navegación. Las del transporte usan servidores locales y DNS inyectado para comprobar límites y cancelación, sin consultar sitios externos.

Las pruebas de Node usan páginas de ejemplo para comprobar el lector genérico y los adaptadores. [Verificar fuentes por URL](../.github/workflows/verify-url-sources.yml) se ejecuta en Linux y Windows. En Linux también compila el puente QuickJS para probar la plantilla en el motor real. La disponibilidad de un sitio externo puede cambiar independientemente de estas pruebas.
