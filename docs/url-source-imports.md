# Agregar fuentes mediante una URL

En **Extensiones → Agregar fuente**, introduce la dirección y pulsa **Agregar fuente**. El diálogo permanece abierto mientras comprueba el catálogo. Se puede cancelar; una respuesta tardía no instala la fuente. Los errores permiten corregir la dirección o reintentar sin perder lo escrito.

## Detección

Las direcciones de TioAnime, AnimeAV1, JKAnime y AnimeYT seleccionan su adaptador incluido. Se reconocen las variantes `www`, HTTP/HTTPS y enlaces internos con parámetros. Se conserva el identificador de la extensión, por lo que añadirla de nuevo actualiza y activa la fuente existente. AnimeYT mantiene el identificador que usaba el importador anterior.

Los enlaces directos MP4 y HLS conservan su dirección y generan una entrada reproducible. No se descarga el video para registrarlo.

Para otros sitios públicos, el lector genérico intenta extraer tarjetas y listas `ItemList` de JSON-LD, títulos, portadas, sinopsis y enlaces de episodios. Detecta video HTML5 y reproductores publicados en la página. Solo sigue búsquedas GET y páginas siguientes que el sitio anuncie; cuando no hay búsqueda, filtra hasta cuatro páginas de catálogo. No inventa números de episodio, reproductores ni direcciones de búsqueda.

Una página con únicamente metadatos de portada, el logo del sitio o enlaces de navegación no se convierte en una ficha de anime. Un catálogo vacío, una respuesta ilegible, un tiempo agotado o una denegación de acceso se muestran como errores de importación.

## Límites

El lector genérico no puede interpretar todos los sitios. Las páginas que requieren ejecutar JavaScript propio, iniciar sesión o completar una verificación pueden necesitar un adaptador específico o abrirse en el navegador. No se ejecutan scripts descargados ni se eluden restricciones del sitio.

El transporte del lector genérico usa peticiones públicas independientes de las cookies de la aplicación, comprueba destinos y redirecciones, limita cada respuesta a 2 MiB y aplica cancelación y tiempos máximos. La navegación permanece dentro del sitio; admite pasar de HTTP a HTTPS en el mismo host y puertos estándar. Una redirección que cambia la ruta/base del documento se rechaza para evitar interpretar sus enlaces relativos contra una dirección incorrecta; en ese caso se puede usar la URL final publicada por el sitio.

La extracción se limita a cuatro páginas, 100 tarjetas por página y 300 episodios por ficha. Son límites de trabajo del lector genérico, no una afirmación de compatibilidad universal.

## Fuentes guardadas anteriormente

Tras una importación de catálogo satisfactoria, los antiguos placeholders de la página principal generados por ERI pueden sustituirse por el adaptador verificado. Solo se retiran scripts que coinciden exactamente con el generador anterior y que no cambiaron durante la comprobación. Se conservan las fuentes editadas, los enlaces individuales, las páginas con parámetros y los servicios de otros puertos.

La instalación prepara un archivo temporal antes de publicar la extensión. Un error o una cancelación anteriores a la publicación conservan el archivo y el runtime previos. Al confirmar, se actualizan fuente, cachés y vistas; las preferencias de activación se restauran si la operación no llega a publicarse.

## Validación

Las pruebas de Flutter cubren normalización, selección de adaptadores, catálogos vacíos, nombres y URLs tratados como datos, identidad estable, cancelación, instalación, actualización y migración. Las pruebas del diálogo comprueban errores, reintentos y navegación. Las del transporte usan servidores locales y DNS inyectado para comprobar límites y cancelación, sin consultar sitios externos.

Los fixtures de Node cubren los tres adaptadores de ejemplo y el lector genérico. El flujo `Verificar fuentes por URL` ejecuta las pruebas en Linux y Windows; Linux también compila el puente QuickJS para probar el template en el motor real.

Durante esta revisión, TioAnime y AnimeAV1 devolvieron catálogos, búsquedas y listas reales de episodios. El acceso HTTP directo al catálogo de JKAnime respondió 403 desde el entorno de comprobación: sus contratos tienen pruebas con fixtures, pero esa respuesta no se presenta como una validación de catálogo en vivo ni como contenido vacío válido.
