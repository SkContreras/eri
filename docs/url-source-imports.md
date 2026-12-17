# Agregar fuentes mediante una URL

En la aplicación de escritorio, abre **Extensiones → Agregar fuente** con el botón **+**. Pega una dirección o elige un ejemplo de AnimeAV1, TioAnime o MangaDex. La aplicación muestra la plantilla detectada antes de contactar al sitio. Puedes añadir un nombre y confirmar la instalación. Al cancelar, una respuesta tardía se descarta. Si hay un error puedes reintentar sin perder lo escrito.

Por ejemplo, al pegar `tioanime.com`, una ficha del mismo dominio o el enlace a `extensions/tioanime.js` en la rama `main` de este repositorio, la aplicación usa el adaptador que ya incluye. Si dejas el nombre en blanco, el archivo instalado coincide byte por byte con la copia incluida y conserva el identificador `tioanime`. El catálogo debe responder con elementos válidos para completar la operación.

La [edición de Microsoft Store 0.1.20](microsoft-store.md) empieza sin fuentes instaladas. Si pegas una página principal HTTPS y dejas el nombre vacío, puedes usar la extensión verificada de GitHub cuando exista para ese dominio. Al pulsar **Agregar fuente**, Eri compara el sitio en tu equipo con los metadatos publicados. Si hay una coincidencia descarga y verifica el código de la versión compatible. Para usar siempre la plantilla local, desmarca esa opción. Un nombre personalizado o la dirección de una sección del sitio también seleccionan el lector local.

Para personalizar el lector en JavaScript, abre [**Extensiones → Crear fuente**](extension-engine.md#g-crear-una-fuente-manual). Puedes probar tu plantilla y guardarla junto a la fuente automática del mismo sitio.

## Detección

El [registro de plantillas](../lib/utils/url_source_template.dart) controla tanto la vista previa como la creación del JS. Reconoce los dominios registrados de TioAnime, AnimeAV1, JKAnime, AnimeYT, AnimeX, AnimeFenix, Katanime, MangaDex y TioHentai. El catálogo de Caminandes se reserva para pruebas. Se incluyen las variantes `www` del dominio principal y los enlaces internos con parámetros. AnimeYT mantiene el identificador del importador anterior.

Para los adaptadores del registro se aceptan las rutas exactas de GitHub `github.com/SkContreras/eri/blob/main/extensions/…` y `raw.githubusercontent.com/SkContreras/eri/main/extensions/…`. El importador utiliza la plantilla de la aplicación instalada incluso si la versión remota cambia. Los archivos externos `.js` se rechazan en este flujo. El botón de código mantiene la importación manual independiente. Revisa el origen y el contenido antes de instalar código de terceros.

Los enlaces directos MP4 y HLS conservan su dirección y generan una entrada reproducible. No se descarga el video para registrarlo.

Para otros sitios públicos, Eri genera una extensión a partir de la URL y de la [plantilla local](../assets/js/url_source_adapter.js). El lector identifica tarjetas, listas `ItemList` de JSON-LD, títulos, portadas, sinopsis y enlaces de episodios. Separa las fichas de las novedades por episodio y descarta enlaces de géneros y navegación. Si la portada está vacía, puede seguir un enlace explícito al directorio del mismo sitio una sola vez. Para buscar, usa el formulario GET anunciado o filtra hasta cuatro páginas del catálogo.

El lector puede reconstruir secciones de HTML que llegan por partes si el documento identifica el lugar de cada sección. Cuando la portada enlaza la ficha y el reproductor por separado, Eri asocia los enlaces por serie y por fuente. Si la ficha publica una lista de números, Eri exige que coincidan el identificador de la serie y la ruta de al menos dos episodios del listado. Un contador de episodios por sí solo no basta.

## Cuándo se agrega una fuente

Al importar una fuente genérica, Eri comprueba hasta las tres primeras fichas de la primera página. Se detiene en cuanto encuentra una lista con al menos un episodio o una ficha con reproductor reconocido. Así puede pasar por alto un próximo estreno. Esta comprobación se hace solo al importar. No comprueba si el video se reproduce.

| Resultado | Acción |
| --- | --- |
| Sin fichas | Eri avisa que no pudo extraer el catálogo y sugiere probar el directorio. |
| Fichas sin enlaces de episodios ni reproductor | Eri avisa que encontró títulos pero no pudo extraer episodios. Se puede probar otro listado. |
| Error de conexión, bloqueo o tiempo agotado sin ninguna ficha válida | Se conserva el error para poder reintentar. |
| Ficha válida | Se instala la extensión y se conserva el catálogo, incluidos los próximos estrenos. |

Una comprobación fallida conserva la instalación anterior. El resultado se aplica a la URL y al contenido observado en ese momento. Se puede volver a probar cualquier dominio.

## Límites

El lector genérico no puede interpretar todos los sitios. Las páginas que requieren ejecutar JavaScript propio, iniciar sesión o completar una verificación pueden necesitar un adaptador específico o abrirse en el navegador. No se ejecutan scripts descargados ni se eluden restricciones del sitio.

El lector genérico usa peticiones públicas independientes de las cookies de la aplicación. Comprueba destinos y redirecciones, limita cada respuesta a 2 MiB y aplica cancelación y tiempos máximos. Admite pasar de HTTP a HTTPS en el mismo host y puertos estándar. Si una redirección cambia la ruta base del documento, pega la URL final publicada por el sitio.

La extracción se limita a cuatro páginas, 100 tarjetas por página y 300 episodios por ficha. Son límites de trabajo del lector genérico, no una afirmación de compatibilidad universal.

## Fuentes guardadas anteriormente

Tras una importación de catálogo satisfactoria, los antiguos placeholders de la página principal generados por ERI pueden sustituirse por el adaptador verificado. Solo se retiran scripts que coinciden exactamente con el generador anterior y que no cambiaron durante la comprobación. Se conservan las fuentes editadas, los enlaces individuales, las páginas con parámetros y los servicios de otros puertos.

Cuando el archivo existente es distinto, el diálogo solicita confirmación para reemplazarlo. El instalador comprueba de nuevo la huella del archivo antes de sustituirlo. Si lo has editado durante la comprobación, se cancela el cambio. Se prepara un archivo temporal y se restauran las preferencias de activación si la instalación falla.

## Reproducción y cambio de servidor

En Windows y Linux, la barra del reproductor web integrado muestra los servidores reconocidos de AnimeYT, Anime-JL, AnimeD23 y Latanime. **Automático** está activado al abrir el reproductor de episodios. Se puede desactivar para elegir cada servidor a mano. Al navegar por el catálogo, los cambios siempre son manuales.

Al abrir un episodio, Eri comprueba si el reproductor inicial ya tiene video. Si sigue cargando después de una segunda lectura, puede elegir otra opción antes de que se agote el tiempo de espera. El servidor inicial queda disponible como alternativa. En Latanime, Eri espera a que aparezca el reproductor antes de cambiar de pestaña.

Con el aprendizaje de calidad activado y el recuerdo de servidores habilitado, Eri usa la resolución, el tiempo de carga, las interrupciones, la proporción de fotogramas perdidos y los fallos de cada servidor conocido para ordenar las opciones según el modo de reproducción. Las mediciones son locales y se guardan por extensión y versión en el historial de calidad. Las opciones numeradas no se recuerdan porque el proveedor puede cambiar entre episodios. Si falta historial, Eri puede dar prioridad a BurstCloud en Anime-JL, Omega y después Abyss en AnimeD23 y MixDrop en Latanime. En ahorro de datos se evita ese cambio anticipado sin mediciones.

HexLoad queda disponible para selección manual. Epsilon puede entrar en la selección automática cuando haya una reproducción confirmada en el historial de esa fuente. Sin mediciones, SaveFiles y DsvPlay quedan al final. Tras un fallo registrado, el modo automático da un descanso inicial de un minuto al proveedor. La espera se duplica por cada fallo consecutivo hasta 16 minutos. Siempre puedes elegir el servidor manualmente.

Eri confirma la reproducción cuando dos mediciones muestran avance. Si el motor informa de fotogramas presentados, su contador también debe avanzar. Si el servidor informa de un error, el tiempo se queda congelado o el reproductor no responde durante el inicio, Eri prueba otra opción ofrecida en ese episodio. Al agotarse las alternativas, la barra lo indica y permite elegir una opción manualmente.

Si aparece **Pulsa reproducir en la página**, el sitio espera una interacción. Una pausa o el final del episodio detienen los cambios automáticos. Algunos reproductores externos son opacos y Eri no puede confirmar si avanzan. En esos casos puedes desactivar **Automático**. Eri no controla las pestañas abiertas en un navegador externo.

Durante una pausa prolongada, la comprobación pasa a realizarse cada 15 segundos. La actividad de audio o el botón de comprobación permiten actualizar el estado antes. Al ocultar el reproductor, Eri pausa los videos accesibles y detiene las comprobaciones. En Windows también solicita la suspensión de WebView2 después de cinco segundos en segundo plano. El servidor puede terminar de enviar datos pendientes.

En el reproductor nativo, una interrupción permite probar otros servidores del mismo grupo de audio. Para retomar la posición, la duración del nuevo video debe coincidir con la anterior con un margen de dos segundos. El cambio entre reproductores web de terceros puede requerir volver al minuto deseado manualmente.

## Validación

Las pruebas de Flutter cubren normalización, selección de adaptadores, catálogos vacíos, nombres y URLs tratados como datos, identidad estable, cancelación, instalación, actualización y migración. Las pruebas del diálogo comprueban errores, reintentos y navegación. Las del transporte usan servidores locales y DNS inyectado para comprobar límites y cancelación, sin consultar sitios externos.

Las pruebas de Node usan páginas de ejemplo para comprobar el lector genérico y los adaptadores. [Verificar fuentes por URL](../.github/workflows/verify-url-sources.yml) se ejecuta en Linux y Windows. En Linux también compila el puente QuickJS para probar la plantilla en el motor real. La disponibilidad de un sitio externo puede cambiar independientemente de estas pruebas.

Para evaluar nuevas estructuras, `test/generic_url_source_adapter.test.cjs` carga directamente la plantilla, incluso en seis dominios que ya tienen adaptador. Los casos reproducen estructuras de HTML con títulos e identificadores ficticios. `test/url_source_adapters.test.cjs` prueba los adaptadores dedicados por separado. Las pruebas de Flutter comprueban su prioridad al pegar una URL. El flujo `Verificar fuentes por URL` ejecuta las pruebas en Linux y Windows. Linux también compila el puente QuickJS.

### Muestra de la revisión del lector genérico

Se reprodujeron localmente las respuestas HTML públicas con QuickJS. Las cantidades describen la primera página de cada muestra y pueden cambiar.

| Dirección | Fichas | Resultado de la comprobación |
| --- | ---: | --- |
| `www.anime-jl.net/animes?genre[]=46&order=created` | 24 | La segunda ficha publicó 12 episodios. Se validan el identificador de la serie y los segmentos de URL de cada episodio antes de resolverlos. |
| `wvw.animed23.com/` | 33 | La primera ficha publicó 11 episodios. Se ordenan por el número de la lista y se eliminan los accesos duplicados. |
| `latanime.org/` | 28 | La primera ficha publicó 11 episodios. El título del carrusel queda separado de la sinopsis. |
| `animeflex.lat/` | 0 | La portada solo proporcionó metadatos y un contenedor para la aplicación web. |
| `www.vsanime.net/` | 15 | El directorio enlazado publicó fichas. En las tres revisadas faltaban los enlaces de episodios. |
| `aniwatchtv.ws/home` | 69 | Las tres fichas revisadas ofrecían botones de reproducción y recomendaciones sin una lista verificable de episodios. |

En otra comprobación con páginas públicas y el motor QuickJS, el lector genérico de Microsoft Store obtuvo 16 fichas en TioAnime y 22 en AnimeAV1. En la ficha de *Demons’ Crest* reconoció 7 episodios y en la de *One Piece*, 50 enlaces visibles. Los lectores específicos de GitHub devolvieron 20 fichas por catálogo.

En `aniflix.uno/`, ambas ediciones leyeron 13 fichas. Para *Overgeared* la portada enlazaba el primer episodio. Eri conserva ese enlace y los parámetros de idioma y servidor. Los demás episodios que el sitio carga al ejecutar su aplicación web pueden quedar fuera de la lista.
