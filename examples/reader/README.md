# Lectores web de Eri

En **Mi biblioteca → Lecturas → Importar** se incorpora una copia al perfil activo. Se admiten CBZ/ZIP y CBR/RAR de un volumen sin contraseña, con imágenes PNG, JPEG, WebP, GIF o BMP. TXT usa UTF-8. EPUB se presenta como texto seguido en el orden del libro, sin maquetación, ilustraciones, scripts ni gestión de DRM. La posición se guarda por página o párrafo. Eliminar la copia conserva el original.

Para leer en línea, usa una extensión de Eri, por ejemplo MangaDex. Toca el centro para mostrar los controles. El marcador abre la descarga del capítulo actual y el seguimiento. Ajustes permite elegir el sentido de lectura o la tira vertical. Las copias de una misma obra y grupo se pueden recorrer sin volver a ejecutar la extensión. La descarga se realiza en primer plano. Se admiten hasta 3000 imágenes, 24 MiB por página y 512 MiB por volumen. El límite del texto importado es de 8 MiB para TXT y 16 MiB de documentos internos para EPUB, con hasta 8 millones de caracteres aproximadamente en el JSON guardado.

## Preparar una fuente

Estos dos ejemplos usan un dominio de demostración y datos de prueba. Están separados del catálogo público. El código se ejecuta con el motor JavaScript de Eri. Los APK de Mihon quedan fuera de este formato.

1. Adapta [manga](extensions/example.manga.js) para manga, manhwa, manhua y cómic, o [fikushon](extensions/example.novel.js) para novelas. Sustituye el sitio y las rutas por una API a la que tengas acceso. Usa el mismo identificador en el archivo, la cabecera y el índice.
2. Implementa `latest(page)`, `search(query,page)` y `detail(id)`. Usa identificadores estables para la obra y cada capítulo. Mantén el orden de los grupos. Envía `episodeNumber` solo si el número es entero positivo. Conserva las fracciones y especiales en el nombre.
3. En `watch(id)`, devuelve `{urls: [...], headers: {...}}` con direcciones HTTP(S) públicas en orden de lectura o `{title, subtitle, content: [...]}` con un párrafo de texto por elemento. Se filtran las cabeceras públicas. No dependas de cookies ni archivos locales.
4. Si implementas `downloadEpisode(id)`, devuelve el mismo esquema o `null` o `false` para impedir la descarga. Si falta el método se usa `watch`. El lector vuelve a resolver las páginas antes de guardarlas y descarta el directorio temporal si falla una página.
5. Ejecuta `node examples/reader/check.mjs --index` para probar ambos ejemplos y regenerar sus hashes. Adapta también los casos simulados y los nombres de paquete del verificador al crear tu propia fuente. Publica `index.json` y `extensions/` bajo la misma base HTTPS. Incrementa la versión semántica al modificar el código. Conserva los finales de línea LF.
6. Configura la URL base en el repositorio de extensiones de Eri. En la edición Store usa la importación de repositorios con revisión individual. Prueba búsqueda, ficha, cambio de capítulo, lectura sin conexión y cancelación.

## Idiomas, ficha y navegación

Devuelve un grupo de capítulos por traducción. Usa códigos como `es-la`, `es`, `en` o `pt-br` en `title`. Conserva un orden estable entre visitas para que las referencias del historial sigan apuntando a la misma edición. Eri recuerda el idioma elegido por perfil y extensión.

Para catálogos grandes, implementa `readerChapters(id, language)` y marca los grupos con `edition: "reader-language"`. En este caso Eri pasa la preferencia guardada como segundo argumento opcional de `detail(id, language)`. Devuelve el grupo elegido con sus capítulos y los demás con `urls: []`. Al cambiar de idioma, Eri solicita únicamente el grupo pendiente. El método devuelve una lista de capítulos con los mismos campos que `urls`.

Incluye `anilistId` numérico en los resultados y la ficha si la fuente indica el ID exacto. En Descubrir se prioriza esa referencia. Para el encabezado utiliza `backdrop` con una imagen horizontal distinta de `cover`, además de `format`, `year`, `status` y `desc` cuando estén disponibles.

## Seguimiento

El botón de progreso envía el último capítulo entero completado a la lista del servicio elegido. Primero consulta el progreso actual para evitar retrocesos. El número de capítulo en la cuenta y la posición local dentro del capítulo son independientes.

AniList utiliza la cuenta conectada en Eri. Con seguimiento automático activo, el lector de imágenes en línea comprueba el ID vinculado y el número del capítulo al llegar a la última página y salir del capítulo o cerrar el lector. Para MyAnimeList y Kitsu se necesita una entrada previa en la lista, el ID de la obra en cada servicio y un token OAuth vigente con permisos de escritura que solo permanece en el diálogo. No introduzcas contraseñas. La sincronización en estos dos servicios es manual.

## Verificación

`flutter test test/reader_library_test.dart test/reader_lifecycle_test.dart test/user_repository_test.dart test/extension_repository_test.dart`

Las muestras locales son imágenes de un píxel y texto sintético. Los casos de red usan respuestas simuladas y no escriben en cuentas reales.
