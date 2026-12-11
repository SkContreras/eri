# Identificar anime desde una captura

Disponible en la rama feat/episode-downloads. La barra lateral de escritorio
tiene una entrada Identificar anime; Android incorpora la página en su navegación.

## Uso

1. Abre **Identificar anime**. Copia una captura y pulsa **Ctrl+V** en esa
   pantalla, usa **Pegar imagen** o elige un archivo con **Seleccionar imagen**.
2. Comprueba la vista previa y pulsa **Identificar anime**. Pegar o seleccionar
   una imagen solo la prepara localmente; la consulta comienza con ese botón.
3. Pulsa la tarjeta del resultado o **Ver episodio**. ERI busca sus títulos
   originales y alternativos en las extensiones de anime habilitadas.
4. Si la ficha y el número del capítulo se pueden verificar, se abre el
   reproductor habitual. Si la fuente tiene el anime pero no un capítulo
   inequívoco, se abre la ficha para elegirlo. Si no se encuentra una fuente,
   la tarjeta permanece disponible con **Buscar por título** y **AniList**.

## Alcance

- Seleccionar JPG, PNG, WEBP, GIF (primer fotograma) o BMP local; reescalar y
  codificar PNG en memoria. Límite de 24 MiB, 32 megapíxeles y 960 px de lado.
- Pegar imagen del portapapeles nativo en Linux y Windows, incluido Ctrl+V.
  Los bitmaps nativos grandes se reducen antes de codificarse para que una
  captura de alta resolución válida no sea rechazada por el tamaño del BMP.
  Un portapapeles vacío y una imagen que excede los límites tienen errores
  distintos.
- En Linux, si no están disponibles los programas de diálogo que utiliza
  `file_picker`, se abre el selector GTK integrado. Cancelar un selector no
  abre otro ni elimina una captura que ya estaba preparada.
- Importar un clip MP4, MOV, M4V, WebM o MKV local (hasta 250 MiB, tres minutos).
  En escritorio requiere ffmpeg y ffprobe en PATH; no se descargan ni instalan
  ejecutables automáticamente. Extrae como máximo tres fotogramas localmente.
- Buscar secuencialmente por trace.moe con anilistInfo y cutBorders=1.
  La coincidencia muestra título, episodio, tiempo, similitud, fotogramas
  coincidentes y vista previa temporal. Conserva el AniList ID, los alias y
  los episodios múltiples o rangos; el enlace AniList abre su ficha exacta.
- La tarjeta busca una fuente dentro de un presupuesto limitado y respeta
  la selección manual, favorita y las preferencias de audio/edición. Un
  error de una extensión permite intentar otras. Se rechazan identidades,
  años o temporadas contradictorios y destinos ambiguos.
- La reproducción usa la numeración declarada de la fuente, nunca la posición
  `episodio - 1`. Al cargar la ficha se comprueban de nuevo el destino, la
  versión de la extensión y el localizador del episodio. El intento se consume
  una sola vez: actualizar la ficha o volver del reproductor no vuelve a
  iniciar el capítulo. No se modifica una vinculación manual de seguimiento.
- El minuto de la captura corresponde a la edición indexada por trace.moe;
  no se aplica como salto automático a otra edición. Rangos, archivos con
  varios episodios o listas de temporadas ambiguas requieren elegir en la ficha.
- Las imágenes no se persisten ni se transmiten hasta que el usuario pulsa
  Identificar. El cliente no usa cookies ni tokens de reproducción. El vídeo
  completo no se envía. Resultados en caché RAM durante dos minutos, máximo
  12 huellas; las vistas previas pueden caducar. El servicio externo recibe
  las capturas y puede aplicar sus propias condiciones de tratamiento.
- Una similitud no es una probabilidad calibrada. No se ocultan coincidencias
  débiles, pero se etiquetan como inciertas. Se descartan resultados adultos
  o de clasificación desconocida antes de mostrar su título o vista previa.
- Si la cuota falla después de uno o más fotogramas, se muestran los resultados
  parciales y se informa del límite. Nunca se usa un proveedor alternativo
  de forma silenciosa.

## Fuera de esta primera integración

No se descargan Reels, TikToks ni otros vídeos a partir de enlaces. Se importa
un clip que el usuario ya tiene o una captura. SauceNAO y modelos visuales
complementarios requieren revisar permisos, claves y tratamiento de datos;
no se configuran todavía. No hay reconocimiento de fan art garantizado,
recorte manual ni recepción de archivos arrastrados. La precisión depende de
que la escena esté indexada; una ilustración o fan art no equivale a un
fotograma del episodio. Una extensión debe ofrecer el anime para reproducirlo.
El portapapeles y la extracción de vídeo en Android no están implementados.

## Verificación

Consultar los workflows de la rama antes de publicar. Los tests unitarios
usan respuestas de ejemplo y un adaptador HTTP para comprobar el POST PNG,
los errores del proveedor y la cancelación. No envían capturas del usuario.
Las pruebas de interfaz ejercitan Ctrl+V, el selector, la vista previa,
la tarjeta, la navegación, los clics repetidos y las respuestas tardías.
Las pruebas del resolver cubren identidad, preferencias y numeración de
episodios con extensiones de prueba. Los tests nativos de clip generan
material sintético y comprueban la extracción local con FFmpeg.

```sh
flutter test --no-pub test/anime_scene_lookup_test.dart test/anime_scene_playback_test.dart test/anime_scene_page_test.dart
```

Las compilaciones de escritorio verifican el código nativo en Linux y Windows.
Las pruebas de widget simulan el canal del portapapeles y el selector: comprobar
también el pegado desde la herramienta de capturas del sistema y una consulta
real con una captura elegida para ese fin.

### Consulta real de referencia

Se comprobó el servicio con la [imagen pública de ejemplo](https://images.plurk.com/32B15UXxymfSMwKGTObY5e.jpg)
enlazada por el [README oficial de trace.moe](https://github.com/soruly/trace.moe/blob/master/README.md).
La imagen pasó por `readSceneImage` y `AnimeSceneLookup.search`, con una sola
petición binaria y respuesta HTTP 200. La primera coincidencia fue
**Is the Order a Rabbit?? Season 2**, AniList **21034**, episodio **1**, con
**99,22 % de similitud**. El resultado corresponde a esa comprobación puntual;
la cuota y el índice del proveedor pueden cambiar. Esta consulta no forma
parte de CI ni demuestra disponibilidad de ese episodio en cada extensión.

Documentación de la API: https://soruly.github.io/trace.moe-api/
Especificación: https://github.com/soruly/trace.moe-api/blob/master/swagger.yaml
