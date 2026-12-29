# Descubrir con AniList

En **Todo**, **Anime**, **Manga** y **Películas**, cada portada representa un ID de AniList. Si una obra aparece de nuevo al cargar otra página, conserva una sola tarjeta. Las temporadas y adaptaciones con ID propio siguen disponibles.

![Catálogo de Descubrir en escritorio](screenshots/descubrir-anilist/descubrir.webp)

## Cómo se eligen las fuentes

1. Elige una portada de anime. La búsqueda en extensiones empieza con ese clic. Pasar el cursor sobre la portada no consulta las fuentes.
2. Sameeri comprueba títulos y datos de la entrega en las fuentes de vídeo habilitadas. Respeta la preferencia manual o favorita. Puedes cancelar la búsqueda.
3. Si encuentra episodios compatibles, abre la ficha con el ID elegido. El motor unificado de escritorio reúne las demás fuentes cuando está habilitado. Una coincidencia de título por sí sola no crea un vínculo permanente.
4. Si no puede verificar una fuente, puedes buscar manualmente el título en **Por fuente**. Si no tienes fuentes de vídeo, puedes añadir una.

**Por fuente** conserva los catálogos de las extensiones, sus filtros y sus reintentos. **Cómic** y **Novela** mantienen la búsqueda en sus extensiones. Cuando eliges un manga o una novela de AniList, Sameeri busca el título en el lector correspondiente.

## Filtros y conexión

El género, el año y el orden se aplican al catálogo completo de AniList. **Filtro avanzado** añade el estado y, para anime, la temporada de emisión.

![Búsqueda de anime de aventura de 2024 ordenado por popularidad](screenshots/descubrir-anilist/filtros.webp)

El permiso **Usar AniList en Descubrir** controla el catálogo en línea. Al activarlo, AniList recibe el texto de las búsquedas enviadas y los filtros. Si se alcanza el límite de peticiones, el botón de reintento respeta el tiempo de espera compartido con la biblioteca. Las páginas ya cargadas siguen visibles si falla la siguiente.

[Vista estrecha](screenshots/descubrir-anilist/compacta.webp) · [Ficha de anime](ficha-anime.md)

Las capturas muestran el contenido de Descubrir renderizado con Flutter y datos públicos de AniList, sin la barra lateral ni la barra superior de la aplicación.
