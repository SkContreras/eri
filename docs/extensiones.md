# Cómo añadir extensiones a Eri

Una **fuente** conecta Eri con un catálogo o un vídeo. Una **extensión** es el archivo JavaScript que le enseña a Eri cómo leer esa fuente. Puedes añadir una web sin programar, instalar un archivo que recibiste o preparar tu propio lector.

## Añadir fuentes en Android

En el [asistente de Eri para Android](android-mobile.md#primer-inicio), toca **Ver fuentes**, marca solo las que conozcas y pulsa **Instalar**. Si ya cerraste el asistente, vuelve a abrirlo desde **Ayuda → Configurar Eri**.

## Instalar desde el catálogo de Sameeri en Windows

En la edición de Microsoft Store, también puedes abrir esta guía en **Extensiones → Tutorial**. Las capturas se guardan en la aplicación y puedes consultarlas sin conexión.

1. En **Extensiones**, pulsa **Ver catálogo**. La aplicación consulta el [repositorio de Sameeri](https://github.com/SkContreras/eri) en GitHub. No tienes que copiar su dirección.

   ![Acceso a Ver catálogo y Tutorial](../assets/store_guide/es-1.png)

2. Busca por nombre, autor o tipo. **Revisar → Ver código** permite inspeccionar el archivo antes de instalarlo. Pulsa **Instalar** solo si confías en el origen. El código JavaScript puede enviar datos por Internet.

   ![Búsqueda de manga y botones Revisar e Instalar](../assets/store_guide/es-2.png)

3. Al ver **Instalada**, cierra el catálogo. En **Extensiones** puedes activar o desactivar la fuente y en **Descubrir** puedes buscar un título.

   ![Extensión instalada con la marca de confirmación](../assets/store_guide/es-3.png)

Para reemplazar una versión instalada, pulsa **Revisar actualización** y confirma el cambio. Si falla la comprobación, actualiza el catálogo y vuelve a intentarlo. En versiones sin **Ver catálogo**, usa **Extensiones → Repositorios** con el mismo enlace.

## Elige cómo empezar

| ¿Qué tienes? | Qué hacer |
| --- | --- |
| Una tarjeta en la [tienda para Microsoft Store](https://eri-watch-party.vercel.app/tienda) | Pulsa **Añadir a Eri**, permite abrir la aplicación de Microsoft Store, comprueba la fuente y pulsa **Instalar**. |
| Un repositorio | Pulsa **Añadir repositorio** en la web o pega su URL en **Extensiones → Repositorios**. Selecciona una o varias extensiones y pulsa **Revisar**. |
| Una ficha del [catálogo web](https://eri-watch-party.vercel.app/extensiones) | En la edición de escritorio compatible, pulsa **Instalar en Eri** y confirma en la aplicación. Si tu versión no reconoce la extensión, guarda el archivo con la flecha y sigue los pasos para archivos locales. |
| Una tarjeta de extensión en un mensaje | Comprueba el remitente. Si confías en la fuente, pulsa **Instalar**. En los adjuntos puedes pulsar **Revisar código** antes. |
| La dirección de un catálogo público | En **Extensiones → Agregar fuente**, pega la URL del directorio de series, elige un nombre opcional y pulsa **Agregar fuente**. |
| Un vídeo MP4 o una lista HLS `.m3u8` | Usa **Agregar fuente** con la URL directa. Eri crea una entrada para ese vídeo. |
| Un archivo `.js` en tu equipo | Abre **Extensiones → Importar archivo JavaScript → Elegir archivo**. Selecciona el archivo, revisa el código y pulsa **Instalar**. |
| Un enlace al archivo `.js` | En **Importar archivo JavaScript**, pega la URL HTTPS directa y pulsa **Importar por URL**. Revisa el código y pulsa **Instalar**. |
| Una clase JavaScript para pegar | Abre **Extensiones → Crear fuente** y sigue los [pasos del editor](#usar-el-editor-de-eri). |

En escritorio, el botón **Importar archivo JavaScript** tiene un icono de subida junto a **Crear fuente**. Si ves el **Repositorio de extensiones**, también puedes elegir una tarjeta del repositorio y pulsar **Instalar**. La edición de Microsoft Store tiene un perfil separado, comienza sin fuentes y permite añadir las tuyas con las opciones de la tabla.

Después de instalar, comprueba que la fuente está activa en **Extensiones**. En **Descubrir**, selecciona esa fuente, busca un título y abre su ficha para elegir temporada y episodio.

## Repositorios en Microsoft Store

Un repositorio es una lista de extensiones disponibles. Puedes abrirla, buscar un nombre o autor y elegir una categoría. Pulsa **Guardar** si quieres volver al repositorio desde la aplicación. **Olvidar** elimina el enlace y conserva tus extensiones.

Antes de instalar, comprueba el origen, el paquete y la versión de cada archivo. **Ver código** muestra el JavaScript que se guardará. La huella SHA-256 permite detectar cambios respecto al índice. El autor del índice también controla las huellas, así que instala únicamente código de confianza. Puedes revisar hasta 20 extensiones por lote, según el tamaño de los archivos.

Para consultar cambios, vuelve a abrir el repositorio guardado o pulsa el botón de actualizar y filtra por **Actualizaciones**. Una versión superior requiere aprobar el reemplazo. Una copia local distinta con la misma versión o una más reciente se conserva. Si la instalación falla para algún archivo, Eri muestra el resultado y conserva los que sí consiguió instalar.

### Formato del índice

Se admite la dirección de un proyecto público de GitHub en la rama `main`, un directorio HTTPS o la URL completa de su `index.json`. El índice es una lista de hasta 300 objetos con `name`, `author`, `package`, `version` (por ejemplo `v1.0.0`), `type` (`bangumi`, `manga` o `fikushon`), `sha256` y `url`. La URL debe ser `extensions/PAQUETE.js` o su equivalente absoluto dentro del mismo directorio. El código debe estar en UTF-8 sin BOM y su cabecera debe coincidir con el índice. Las fuentes para adultos y los identificadores internos quedan excluidos.

## Probar el ejemplo

1. Descarga [mi-estudio.js](ejemplos/mi-estudio.js). Si ves el código en GitHub, usa el botón de descarga del archivo. Conserva la extensión `.js`.
2. Impórtalo con **Elegir archivo**. Verás **Mi estudio · Demo**. El catálogo va dentro del script. El dominio `studio.example.org` solo identifica la ficha de prueba.
3. Busca **Muestras de vídeo**. Comprueba también que una búsqueda como `inexistente` no ofrece coincidencias en esta fuente.
4. Reproduce **Flor** en la temporada 1 (MP4 de MDN) y **Prueba HLS** en la temporada 2 (HLS de Mux). Comprueba que aparece imagen y avanza el contador en ambos. Los vídeos se sirven desde Internet.

## Conectar tu propia web

Prueba primero **Agregar fuente** con la página que enumera las series. Cuando Eri reconoce las fichas, temporadas y vídeos de un catálogo público compatible, ya puedes [compartir la fuente](#compartir-por-chat). Cuando el catálogo necesita reglas propias, elige uno de estos caminos.

### Si puedes publicar un catálogo JSON

1. Copia [catalogo.json](ejemplos/catalogo.json). Cada objeto de la lista representa una obra. Usa una `url` estable y única para su ficha. Dentro de `episodes`, coloca un grupo por temporada y en `urls` los episodios en orden. Para un corto basta un grupo con un vídeo.
2. Sustituye los datos de muestra y publica el JSON en tu servidor HTTPS. Usa URLs absolutas de tus propios vídeos o de tu proveedor autorizado. La plantilla reconoce rutas terminadas en `.mp4` y `.m3u8`.
3. En la copia de `mi-estudio.js`, cambia la cabecera y sustituye `catalogoUrl = ""` por `catalogoUrl = "https://tu-dominio.org/catalogo.json"` con tu dirección real. Puedes quitar el método `ejemplo()` y la línea que llama a `this.ejemplo()` si ya tienes un catálogo.
4. Importa el **archivo cambiado** y repite las pruebas con tus títulos. Este formato JSON pertenece a la plantilla. El lector es el archivo `.js` que instalas en Eri.

La plantilla busca en una sola página y reutiliza el JSON durante 60 segundos en la misma instancia. Para añadir episodios basta con actualizar el JSON si mantienes su estructura. Si cambia el código del lector, actualiza su versión y distribuye el nuevo archivo.

### Si tu web ya tiene su propio formato

Copia el [prompt para analizar tu web y generar el script](prompt-extension.txt). Rellena la URL, el autor, el identificador y la licencia. Añade una ficha y un episodio de referencia si los tienes. Adjunta el script de ejemplo como referencia opcional. Revisa las direcciones y el código que te devuelva el asistente antes de probarlo.

Si los datos solo aparecen después de ejecutar la aplicación web en un navegador, facilita una API pública documentada o una muestra de los datos que puedes publicar. Evita compartir cookies, credenciales o enlaces privados.

### Usar el editor de Eri

1. En **Extensiones → Crear fuente**, escribe la dirección pública del catálogo y, si quieres, un nombre.
2. Para usar el ejemplo, sustituye la plantilla por el texto desde `export default class extends Extension {` hasta la última llave, incluida. El editor genera la cabecera con `@author ERI` y `@license MIT`. Para conservar tu propia cabecera e identificador, usa la importación del archivo completo.
3. Revisa el código antes de pulsar **Probar fuente**. Esta acción lo ejecuta y comprueba el listado y hasta tres fichas en busca de episodios. Si lo modificas, vuelve a probar.
4. Pulsa **Guardar fuente**. Haz una búsqueda y reproduce un episodio para comprobar las dos operaciones que la prueba del editor deja pendientes.

## Qué debe devolver el script

Cada método recibe el enlace de la etapa anterior. Si el catálogo devuelve una URL de ficha, `detail` debe reconocer esa misma URL. Al abrir un episodio, Eri entrega su propia URL a `watch`.

| Método asíncrono | Resultado esperado |
| --- | --- |
| `latest(page)` | Lista de fichas con `title`, `url` y, si existe, `cover`. Empieza en 1 y devuelve `[]` al terminar. |
| `search(query, page)` | Fichas con los mismos identificadores que el listado. Una búsqueda sin coincidencias devuelve `[]`. |
| `detail(url)` | Objeto con `title`, sinopsis opcional en `desc` y grupos en `episodes`. Cada grupo tiene `title` y `urls`. Cada episodio tiene `name` y `url`. Usa `seasonNumber`, `episodeNumber` y `thumbnail` si dispones de ellos. |
| `watch(url)` | Para vídeo directo, `{ type: "mp4", url, headers: {} }` o `{ type: "hls", url, headers: {} }`. Para una página de reproducción autorizada usa `type: "browser"`. |
| `createFilter()` | Devuelve `{}` si la fuente carece de filtros. |

El método opcional `checkUpdate(url)` puede devolver el nombre del último episodio publicado.

Para distribuir el archivo, conserva las marcas `==JiruHubExtension==` y `==/JiruHubExtension==` del ejemplo y las ocho líneas de metadatos. Usa `@type bangumi` para vídeo. Personaliza `@name`, `@author`, `@lang`, `@license` y `@version`. La licencia del script y los derechos de los vídeos se gestionan por separado.

- **Identidad.** Elige un `@package` único y estable, por ejemplo `com.miestudio.series`. Evita el prefijo reservado `urlsource.` y los identificadores de otras extensiones. Para compartir usa en `@webSite` el origen HTTPS público de tu sitio, sin credenciales, puerto, consulta ni fragmento.
- **Ejecución.** Escribe una única declaración `export default class extends Extension {` en su propia línea. El archivo independiente se ejecuta en QuickJS. Usa `fetch` con una URL completa o `this.request("/ruta")` con un origen en `@webSite`. Las funciones de Node y el DOM del navegador no están disponibles.
- **Tamaño y red.** La importación manual admite hasta 2 MiB. El chat admite hasta 512 KiB por archivo. El lector importado usa conexiones públicas sin las cookies del perfil y admite hasta 2 MiB por respuesta de datos. Para catálogos grandes, divide el listado en páginas y carga la ficha al abrirla.

### Reproducción integrada y compatibilidad

Si controlas el servidor, publica los vídeos por HTTPS en el puerto estándar 443. Para un MP4 directo en el puerto 183, comprueba primero que la instancia indique `this.supportsGuardedMp4 === true`. En ese caso, devuelve `type: "mp4"` con el enlace público terminado en `.mp4`. El reproductor integrado valida el destino y la firma del archivo. El servidor debe servir el vídeo directamente, sin redirecciones ni credenciales. Para saltar a otra posición debe admitir solicitudes de intervalo de bytes. La excepción de puerto se limita a la reproducción integrada.

En `watch(url)` puedes incluir `browserFallbackUrl: url` si el episodio tiene una página pública en el mismo origen que `@webSite`. Eri solo acepta la URL de episodio recibida. Para versiones anteriores que carezcan de la capacidad anterior, devuelve `{ type: "browser", url, headers: {} }` cuando solo esté disponible ese MP4. Incluye `downloadAllowed: false` si el contenido se ofrece exclusivamente para reproducción.

## Compartir por chat

1. En **Extensiones**, abre el menú **…** de la fuente instalada y pulsa **Compartir con un amigo**. Ambos deben tener una versión compatible con adjuntos y ser amigos en Eri.
2. Si compartes un archivo propio, usa **Ver código** y comprueba que puedes distribuirlo y que no contiene secretos. Al elegir al contacto envías una copia completa. Para un catálogo genérico compatible, el otro equipo reconstruye la fuente a partir del nombre y la URL pública. Para compartir un único MP4 o HLS, envía su enlace y pide al destinatario que use **Agregar fuente**.
3. El destinatario ve la tarjeta y puede pulsar **Instalar** con un clic. Para un archivo adjunto, **Revisar código** permite inspeccionarlo antes. Abrir la conversación o pegar un enlace de texto no instala nada.
4. En el otro equipo, busca una serie de la fuente, abre la ficha y reproduce un episodio. Los vídeos siguen alojados en el servidor del creador o su proveedor.

No hace falta publicar el archivo en GitHub. Eri verifica el tamaño, los metadatos y la huella SHA-256 del adjunto. Si la huella cambia, Eri rechaza la copia. La autoría y la seguridad del código requieren una revisión aparte. Un script puede contactar servidores externos o bloquear la aplicación.

## Resolver problemas

| Síntoma | Qué comprobar |
| --- | --- |
| La URL del script falla | Abre el enlace y comprueba que devuelve directamente JavaScript por HTTPS. Para servirlo usa `application/javascript`, `text/javascript` o `text/plain`. También puedes descargar el archivo y usar **Elegir archivo**. |
| El catálogo aparece vacío | Prueba la dirección del directorio de series. Si usas el ejemplo, comprueba que la respuesta del JSON empieza con `[` y que cada ficha tiene una URL única. |
| Hay fichas sin episodios | Comprueba que las primeras fichas tienen episodios publicados y que cada grupo contiene `urls`. Un contador por sí solo no ofrece enlaces. |
| Se instala pero el vídeo no avanza | Comprueba el resultado de `watch`. Revisa que el MP4 o la lista HLS y sus segmentos estén disponibles sin sesión y que no se esté devolviendo HTML como vídeo. |
| La tarjeta dice que ya está instalada | El chat conserva la copia existente, incluso si está desactivada. Para actualizar un archivo propio, importa la nueva versión manualmente, revisa el cambio y confirma el reemplazo. |
| Solo recibiste texto o una tarjeta antigua | Pide al remitente que use **Compartir con un amigo** desde una versión actualizada. |

Más detalles en la [guía del editor y del motor](extension-engine.md#g-crear-una-fuente-manual) y en los [modelos de datos de Eri](../lib/models/extension.dart).
