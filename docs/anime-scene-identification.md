# Identificar anime desde una captura

Abre **Identificar anime** en la barra lateral de Eri. Usa **Pegar imagen**
o **Ctrl+V** en Linux y Windows, **Seleccionar imagen** para elegir un archivo
o **Importar vídeo corto** en escritorio. Ver la miniatura solo prepara la
imagen en el dispositivo. Puedes quitarla o probar otro buscador sin perder
los resultados de la escena.

## Elegir el buscador

| Si tienes… | Pulsa | Qué obtienes |
| --- | --- | --- |
| Un fotograma del episodio | **Identificar escena** | trace.moe busca el anime, el episodio y el minuto a partir de las capturas visibles. |
| Una cara reconocible, incluso en un dibujo | **Identificar personaje** | AnimeTrace propone personajes y obras a partir de la captura seleccionada. |
| Una ilustración o un fondo | **IQDB → Buscar con IQDB** | Pistas sobre la obra o la publicación de origen. Puedes corregir el título y pulsar **Buscar en Eri**. |

Estas tres búsquedas funcionan en la aplicación sin configurar claves. Al
importar un clip, pulsa una miniatura para elegir qué fotograma usar con
AnimeTrace, IQDB o el visor. El marco y el número indican la selección.
Solo **Identificar escena** consulta varios fotogramas.

En una coincidencia de escena, pulsa **Ver episodio** para buscarlo en las
extensiones de vídeo activas. Si Eri encuentra la obra pero no puede comprobar
el episodio, abre la ficha para que elijas. **Buscar por título** conserva la
búsqueda manual. El enlace de **AniList** abre el navegador externo.

Una coincidencia de personaje señala una obra posible. Pulsa **Buscar en Eri**
para abrir **Descubrir** con el filtro **Vídeo**. Si la obra viene en japonés,
Eri intenta recuperar la grafía usada en el catálogo a partir de los títulos ya
reconocidos o del índice local. Si activaste los metadatos de Descubrir,
también puede consultar el nombre de la obra en AniList. Si hay varias
coincidencias o la consulta falla, conserva el texto original. Una pista de
personaje o ilustración nunca inicia un episodio ni vincula una ficha por sí sola.

## Visor de Linux

1. Elige **SauceNAO** o **Yandex Visual Search** y pulsa **Abrir en Eri sin clave**.
   IQDB también ofrece **Usar el visor de Eri**.
2. En Yandex, abre el icono de cámara de la página. Pulsa **Adjuntar captura**
   en la barra superior de Eri. La web puede iniciar la búsqueda en ese momento
   o pedirte que pulses su botón de búsqueda.
3. Marca el nombre del anime en la página y pulsa **Usar selección**. También
   puedes escribir el título en la barra inferior. Corrígelo si incluye el
   número del episodio y pulsa **Buscar en Eri**.
4. Vuelve con **← Eri** para conservar la vista previa sin buscar un título.

El visor abre la página pública del proveedor en una sesión temporal. El
sitio puede exigir verificación, limitar las búsquedas o cambiar su formulario.
Los enlaces a otros dominios se bloquean en este visor. Si falla, puedes
volver y probar otra opción. En **Más opciones** se mantienen el navegador
externo, la exportación del PNG cuando esté disponible y las API propias de
SauceNAO y Yandex Cloud. Usar una API propia puede generar cargos. El visor
integrado de estas webs está disponible en Linux.

## Alcance

- Eri acepta JPG, PNG, WEBP, GIF (primer fotograma) y BMP de hasta 24 MiB y
  32 megapíxeles. Reduce el lado mayor a un máximo de 960 px y prepara un
  PNG en memoria.
- En Linux y Windows puedes pegar una imagen desde el portapapeles con Ctrl+V.
  Los bitmaps nativos grandes se reducen antes de codificarse para que una
  captura de alta resolución válida no sea rechazada por el tamaño del BMP.
  Un portapapeles vacío y una imagen que excede los límites tienen errores
  distintos.
- En Linux, si no están disponibles los programas de diálogo que utiliza
  `file_picker`, se abre el selector GTK integrado. Cancelar un selector no
  abre otro ni elimina una captura que ya estaba preparada.
- En escritorio puedes importar un clip MP4, MOV, M4V, WebM o MKV de hasta
  250 MiB y tres minutos. Eri usa ffmpeg y ffprobe si están en PATH para
  extraer hasta tres fotogramas. No instala ejecutables automáticamente.
- Eri consulta trace.moe de forma secuencial con anilistInfo y cutBorders=1.
  La coincidencia muestra título, episodio, tiempo, similitud, fotogramas
  coincidentes y vista previa temporal. Conserva el AniList ID, los alias y
  los episodios múltiples o rangos. El enlace de AniList abre la ficha exacta.
- La tarjeta busca una fuente dentro de un presupuesto limitado y respeta
  la selección manual, favorita y las preferencias de audio/edición. Un
  error de una extensión permite intentar otras. Se rechazan identidades,
  años o temporadas contradictorios y destinos ambiguos.
- La reproducción usa la numeración declarada de la fuente, nunca la posición
  `episodio - 1`. Al cargar la ficha se comprueban de nuevo el destino, la
  versión de la extensión y el localizador del episodio. Actualizar la ficha o
  volver del reproductor no reinicia el capítulo. Se conservan las vinculaciones
  manuales de seguimiento.
- El minuto de la captura corresponde a la edición indexada por trace.moe.
  Eri evita saltar a ese minuto en otra edición. Rangos, archivos con
  varios episodios o listas de temporadas ambiguas requieren elegir en la ficha.

## Privacidad y límites

- Cada consulta se inicia por separado. Las búsquedas directas no comparten
  claves de la cuenta, cookies de reproducción ni el vídeo original. La
  memoria de resultados de trace.moe tiene un límite de doce entradas y dos
  minutos. AnimeTrace conserva en Eri solo el identificador del modelo activo
  durante treinta minutos para reutilizarlo entre consultas de esa pantalla.
- Abrir el visor conecta con la web sin incluir la captura en la URL. El
  botón **Adjuntar captura** comparte el PNG con el formulario de esa web.
  Los servicios externos aplican sus propias condiciones, filtros y cuotas.
  Eri no descarga automáticamente las imágenes de las pistas de IQDB.
- Una similitud no es una probabilidad. Eri etiqueta las coincidencias débiles
  y descarta los resultados de trace.moe adultos o sin clasificación. Los
  resultados de personaje se muestran como texto y pueden ser inciertos.
- Si un servicio falla, se mantienen los resultados disponibles. Probar otro
  proveedor siempre requiere una acción. No se descargan clips desde enlaces.
  El portapapeles de imágenes y la extracción de vídeo no están disponibles
  en Android.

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
flutter test --no-pub test/anime_scene_*test.dart test/anime_character_lookup_test.dart
node --test test/scene_search_web.test.cjs
```

Las compilaciones de escritorio verifican el código nativo en Linux y Windows.
Las pruebas de interfaz simulan el canal del portapapeles y el selector.
Para probar la aplicación compilada, pega una imagen pública y comprueba
que el visor devuelva el título a Descubrir.

### Consulta real de referencia

Se comprobó el servicio con la [imagen pública de ejemplo](https://images.plurk.com/32B15UXxymfSMwKGTObY5e.jpg)
enlazada por el [README oficial de trace.moe](https://github.com/soruly/trace.moe/blob/master/README.md).
La imagen pasó por `readSceneImage` y `AnimeSceneLookup.search`, con una sola
petición binaria y respuesta HTTP 200. La primera coincidencia fue
**Is the Order a Rabbit?? Season 2**, AniList **21034**, episodio **1**, con
**99,22 % de similitud**. El resultado corresponde a esa comprobación puntual.
La cuota y el índice del proveedor pueden cambiar. Esta consulta no forma
parte de CI ni demuestra disponibilidad de ese episodio en cada extensión.

Con la misma imagen de referencia, AnimeTrace identificó a Rize Tedeza de
**Gochuumon wa Usagi desu ka?** e IQDB devolvió una pista con ese título.
En Linux se comprobó la carga manual en los formularios públicos de
[SauceNAO](https://saucenao.com/) y [Yandex](https://yandex.com/images/).
Los resultados, tiempos de espera y límites dependen de cada proveedor.

Consulta la [API de trace.moe](https://soruly.github.io/trace.moe-api/),
la [documentación de AnimeTrace](https://www.animetrace.com/en/api-docs/)
y la [página pública de IQDB](https://iqdb.org/).
