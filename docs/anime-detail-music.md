# Detalle, temporadas y música

## Una ficha coherente desde Inicio y Buscar

Inicio transmite al detalle la identidad y el contexto del anime recomendado mediante `SearchCatalogHint`. El controlador puede reutilizar una identidad local ya reconocida, pero la vuelve a comprobar con la ficha actual de la fuente. Un enlace de Inicio no modifica el ID manual de seguimiento ni sirve por sí solo como prueba de que una fuente corresponde a esa obra.

`DetailReleasePresentation` reúne el título, la sinopsis, el póster, el fondo y el ID de la entrega seleccionada. AniList aporta el arte de cada entrega. TMDB conserva portadas, nombres, sinopsis y títulos alternativos de sus temporadas. Estos nombres permiten identificar temporadas cuando la fuente y TMDB usan idiomas distintos. Una equivalencia ambigua no se resuelve eligiendo una temporada por su posición en una lista.

La cabecera, el botón de continuar y Música usan la misma selección. Cuando una temporada TMDB agrupa varias entregas o cours de AniList, el selector ofrece una opción por entrega y filtra sus episodios. Cambiar entre esas partes reutiliza la caché de miniaturas de la temporada. El catálogo conserva sus claves canónicas de episodio y el progreso existente. Las listas originales y unificadas comparten `DetailEpisodeToolbar` y la tarjeta de episodio. Cada tarjeta incluye una imagen panorámica, número de capítulo, botón de reproducción, título, fuente, calidad, avance y duración. La calidad mostrada procede de observaciones reales de reproducción.

Las miniaturas usan las equivalencias de episodios y temporadas verificadas. Al cambiar de temporada se descartan las respuestas pendientes de la selección anterior. Si faltan imágenes, Eri puede consultar ani.zip y validar sus equivalencias antes de mostrar fotogramas de TheTVDB. Las imágenes de otras fuentes verificadas también sirven de respaldo. Si no existe una miniatura específica, se identifica la imagen de la serie como tal. Una duración ausente se muestra sin inventar un valor.

Si AniList limita temporalmente las consultas, la ficha avisa y conserva la lista original. Al terminar la espera, Eri vuelve a consultar los metadatos hasta dos veces. Cerrar la ficha, sustituir la identificación manual o revocar el permiso cancela la consulta pendiente. El selector muestra la temporada confirmada al principio del título. Cuando una temporada está dividida en partes, utiliza la parte o la fecha disponibles.

En español se priorizan las descripciones disponibles en ese idioma para la entrega elegida. Eri convierte las etiquetas HTML en texto y párrafos antes de mostrarlo. Si solo hay una sinopsis en otro idioma, la conserva. No se envían textos a un servicio de traducción.

## Compartir una ficha

Pulsa **Compartir** para copiar el enlace, enviarlo a una amistad o añadirlo a tu biografía. La biografía conserva su texto y se publica al guardar los cambios. El chat muestra una tarjeta con **Ver anime** o **Ver episodio**. El título, la descripción y la portada provienen de los datos locales y de las consultas de catálogo permitidas. Si Eri encuentra una fuente activa que coincide con el identificador, abre la ficha correspondiente. Si la coincidencia es dudosa, puedes buscar una fuente manualmente.

En **Ver en sitios oficiales** aparecen los servicios que el catálogo asocia a esa entrega. Al pasar el puntero por un icono puedes ver el nombre. El acceso abre el navegador predeterminado. La disponibilidad depende del país y del servicio.

## Biblioteca de música de escritorio

**Explorar** reúne la canción actual, la cola y las recomendaciones. En **Información** puedes elegir una entrega, artista, estudio, serie o temporada para buscar más canciones. **Ficha del anime** abre una fuente habilitada que coincida con la obra. Si la canción corresponde a un único episodio, se ofrece un enlace a ese capítulo. Al volver a consultar la lista, Eri valida la edición y el enlace del episodio.

**Galerías** permite filtrar el catálogo de AnimeThemes y **Temporada actual** sigue el trimestre y el año. El corazón guarda canciones en favoritos. Las listas personales se guardan en el dispositivo. La navegación y las recomendaciones usan el catálogo GraphQL de AnimeThemes. La reproducción automática de canciones relacionadas es opcional.

En **Ajustes → Reproducción y lectura → Música al cambiar de pestaña** puedes elegir **Vídeo flotante**, **Solo audio** o **Pausar al salir**. Arrastra el minirreproductor para moverlo. Pulsa el título para volver a Música. Al cerrar el minirreproductor termina la reproducción y se mantienen la cola y la selección durante la sesión. El audio y vídeo nativos comparten el mismo reproductor. En modo de solo audio se desactiva la pista de vídeo. Un vídeo incrustado de YouTube requiere que su página esté visible.

## AnimeThemes en la ficha

La pestaña **Música** está disponible en el detalle de anime de escritorio y Android. Su permiso es independiente y está desactivado inicialmente. Se puede activar desde la propia pestaña o desde **Ajustes → Catálogo y privacidad → Música de AnimeThemes**.

Solo se consulta la entrega seleccionada cuando se abre Música. La petición a `https://api.animethemes.moe/anime` filtra por el recurso AniList y su ID, e incluye:

```text
resources,images,animethemes.song.artists,animethemes.animethemeentries.videos.audio
```

Una consulta rápida solo usa REST. Si pasan tres segundos, Eri también consulta GraphQL para la misma entrega y utiliza la primera respuesta válida. Cuando REST agota el plazo, devuelve un error de servidor o falla su validación, GraphQL puede responder sin repetir la búsqueda en otras temporadas. Tras una demora o un error de servidor se omite REST durante el plazo de `Retry-After` o, si falta, un minuto. Un límite HTTP 429 pausa ambas vías y la pestaña muestra el tiempo restante.

Cada tema conserva su OP o ED, nombre, artistas, episodios de uso y enlaces. Eri comprueba el identificador de AniList y exige indicadores explícitos de spoilers y contenido para adultos. Una imagen o un intérprete ausente no invalida los temas que superan esas comprobaciones. Entre las versiones permitidas se elige la primera con audio válido, dando preferencia a Ogg dentro de esa versión. Si ninguna tiene audio, el tema conserva sus datos y su enlace sin ofrecer reproducción de audio. Eri valida las direcciones HTTPS de AnimeThemes al leerlas y al reproducirlas.

YouTube y Spotify son enlaces al navegador. Cuando no hay un enlace directo validado en los recursos de la canción, se construye una búsqueda escapada por título y primer artista. No se usan como proveedores de audio ni requieren claves de API. El endpoint de anime se consulta con los includes documentados; no se supone que admita `song.resources` como include adicional.

## Reproducción y ciclo de vida en la ficha

`MusicController` pertenece a `DetailPageState`. Cambiar entre las pestañas de esa ficha conserva el audio. Cargar la lista no crea un reproductor ni empieza a sonar: hace falta una acción del usuario. Hay controles de reproducción/pausa, anterior, siguiente y posición.

El controlador adquiere un arrendamiento de `PlaybackIsolation` antes de crear el `Player` de media_kit. No crea un `VideoController`. Al iniciar un episodio o abrir un tráiler, se detiene la música y se espera la liberación del reproductor; una reserva de episodio también invalida la reproducción pendiente. Cambiar la entrega, revocar permisos, ocultar la página o cerrarla detiene y libera el audio. Una autorización nueva no reactiva operaciones de una autorización anterior.

La lista permanece en el controlador aunque el widget de la pestaña se destruya. Android escucha la selección real del `TabController`, por lo que precargar una pestaña fuera de pantalla no provoca consultas a AnimeThemes.

## Caché y privacidad

Eri guarda los resultados con temas durante siete días y las respuestas vacías confirmadas durante 24 horas. Un error de red, un formato inválido y una lista descartada por los filtros generan avisos distintos y permiten repetir la consulta. Ninguno de estos casos genera una entrada vacía en la caché. Si falla el guardado, la ficha indica que los resultados se conservan en memoria y avisa si falta espacio en el disco.

La caché distingue la entrega y el ajuste de contenido para adultos. Revocar el permiso cancela las solicitudes activas y elimina esta caché.

AnimeThemes recibe el ID consultado y las conexiones necesarias para servir el audio al reproducirlo. No recibe valoraciones, historial de reproducción, URLs de extensiones ni credenciales de AniList. Los enlaces a YouTube y Spotify se abren únicamente al pulsarlos.

## Comprobaciones

Las pruebas de proveedor usan un JSON sintético identificado como tal. Cubren parsing, identidad de recursos, dominios permitidos, spoilers/NSFW, caché, reintentos y cambios de permiso. Las pruebas de reproducción usan un backend controlable para comprobar creación, apertura, cancelación, liberación y exclusión con episodios. Las pruebas de widgets cubren temporadas, respuestas tardías, progreso, controles, pantallas estrechas y carga diferida de Música.

El flujo **Verificar detalle y música** ejecuta comprobaciones en Linux y Windows. Las pruebas de la biblioteca verifican también la navegación entre pestañas con un único reproductor, la cola al cerrar la vista flotante, la revocación de permisos y la entrega del control al reproductor de episodios. La disponibilidad de los servicios externos puede variar.
