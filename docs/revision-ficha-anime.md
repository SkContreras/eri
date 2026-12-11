# Revisión de la ficha de anime

Código revisado en `fix/bugs-and-stability` sobre `2e7063ca17b41749727356b9398dc11b8b6316ce`. Se compararon la búsqueda por nombre, la apertura desde Inicio y la ficha de una temporada con historial previo.

La captura de «Tokyo Ghoul:re 2» muestra 12 de 12 episodios con fuente y el rótulo «Imagen de la serie». La ficha ya tiene destinos de reproducción, pero los datos descriptivos siguen una ruta de carga distinta. Los casos controlados de esta revisión reproducen resultados equivalentes. Para atribuir esa captura a un servicio concreto haría falta una captura de solicitudes de esa sesión.

## P1 · Una búsqueda exacta puede abrir otra temporada

La búsqueda ordena primero la coincidencia exacta. Al agrupar temporadas bajo una tarjeta de serie, la proyección pone primero las fuentes de la temporada raíz y pierde la temporada que coincidió con el texto como criterio de apertura. Solo se conserva una temporada si la pantalla recibió un ID preferido al navegar. Al escribir el título, la puntuación de la fuente puede decidir también qué temporada se abre.

Se reprodujo con «Hoshi Season 2» y dos temporadas verificadas. El catálogo ordenó primero el ID 43, correspondiente a la secuela, pero al pulsar la tarjeta abrió `/a1`, correspondiente al ID 42. La tarjeta debería conservar la temporada que coincidió con el título y usar el motor para elegir una fuente disponible de esa temporada.

[Orden de la consulta](../lib/views/pages/search/catalog_results.dart#L160-L180) · [Agrupación por serie](../lib/views/pages/search/catalog_results.dart#L377-L393) · [Elección del destino](../lib/views/pages/search/unified_catalog.dart#L176-L220)

## P1 · El historial cambia la temporada solicitada al abrir la ficha

Al entrar a la ficha unificada, el selector prioriza el episodio con progreso más reciente de toda la serie sobre la temporada de entrada. Si dos partes comparten una temporada en TMDB, vuelve a aplicar esa prioridad dentro de la sección. La cabecera y la lista de episodios siguen la temporada activa que resulta de esa decisión.

Se reprodujo abriendo la temporada 2 con fuentes verificadas para ambas. La ficha seleccionó el ID 42 con el historial vacío y pasó al ID 41 al recibir únicamente el progreso de la temporada 1. La entrada explícita, la selección manual y la acción de reanudar deben conservar sus respectivas intenciones. El historial puede elegir el episodio de reanudación dentro de la temporada solicitada.

[Selección de temporada](../lib/views/widgets/detail/anime_detail_view.dart#L550-L582) · [Selección de entrega en la temporada](../lib/views/widgets/detail/anime_detail_view.dart#L585-L628)

## P2 · Los datos de la tarjeta de origen pueden impedir enriquecer la ficha

Buscar pasa los datos de su resultado al abrir la ficha. Continuar viendo puede abrir la misma URL con los datos de reanudación. Si el ID del resultado de Buscar contradice una portada actual o un vínculo ya verificado, el controlador cancela toda la resolución oficial antes de evaluar si la propia ficha confirma ese vínculo. La navegación puede producir fichas distintas incluso con el mismo proveedor y la misma URL.

Se verificó que un resultado con ID 43 veta la ficha aunque la portada actual y el vínculo guardado coincidan en 42. La comprobación existente también cubre el caso en que el resultado contradictorio sea la única evidencia de la ficha. La corrección debe descartar el dato contradictorio de la tarjeta y exigir corroboración independiente antes de publicar la estructura, manteniendo el veto cuando la identidad siga siendo ambigua.

[Distintos datos de navegación](../lib/router/router.dart#L144-L156) · [Salida anticipada antes de resolver la identidad](../lib/controllers/detail_controller.dart#L400-L433) · [Comparación de IDs](../lib/data/services/search_catalog_hint.dart#L76-L94)

## P2 · La fuente que gana para reproducir decide también el nombre y la duración

La tarjeta recorre varias fuentes verificadas para encontrar una miniatura, pero solo usa el nombre y la duración de la primera fuente, salvo que disponga de datos de TMDB, progreso o una equivalencia de reproducción. La duración habitual obtenida de AniList llega al modelo de presentación y queda sin uso en la interfaz.

Se reprodujo con dos fuentes verificadas para el mismo episodio. La tarjeta mostró la miniatura de la segunda, omitió su título y dejó la duración en «—» pese a que esa fuente incluía 23:52 y la entrega tenía una duración habitual de 24 minutos. El título puede completarse desde los datos del episodio canónico. La duración exacta requiere una edición compatible. La duración habitual puede mostrarse como estimación separada del progreso y del tiempo de reproducción.

[Nombre, miniaturas y duración de la tarjeta](../lib/views/widgets/detail/anime_detail_view.dart#L3126-L3182) · [Duración disponible en el modelo de presentación](../lib/data/services/detail_release_presentation.dart#L196-L211)

## P2 · Un desacuerdo anterior corta la carga de datos de las temporadas siguientes

La asociación automática con TMDB se detiene en la primera diferencia de fecha o cantidad de episodios. Las temporadas posteriores dejan de comprobarse aunque su fecha y su cantidad coincidan. El catálogo conserva los episodios reproducibles bajo su ID de entrega, pero sin una temporada TMDB asignada. La ficha omite entonces la solicitud de miniatura, título y duración de TMDB para esos episodios.

Se reprodujo con dos temporadas de dos episodios. Al cambiar únicamente el conteo TMDB de la primera de dos a tres, la segunda perdió su asociación con TMDB y conservó sus dos episodios reproducibles. Las temporadas posteriores deben poder validarse individualmente cuando exista evidencia inequívoca de la edición, su fecha, su cantidad y su numeración. Las partes divididas deben conservar sus equivalencias verificadas.

[Interrupción de la asociación](../lib/data/services/official_anime_structure.dart#L274-L304) · [Sección por entrega sin temporada TMDB](../lib/data/services/unified_episode_catalog.dart#L164-L177) · [Condición para solicitar los datos de episodios](../lib/views/widgets/detail/anime_detail_view.dart#L2710-L2715)

## P3 · Un fallo temporal de Kitsu deja la miniatura de respaldo durante toda la visita

Kitsu se consulta para las imágenes cuando se conoce el ID de MyAnimeList y la cantidad de episodios. Una página de imágenes queda marcada como intentada incluso si la respuesta indica que el fallo es recuperable. El botón de reintento de episodios solo cubre TMDB.

Se reprodujo devolviendo un fallo recuperable en la primera solicitud. Tras avanzar 30 segundos en el reloj de la prueba, la ficha seguía con un único intento. Cambiar de temporada y volver permitió un segundo intento y recuperó la miniatura. Se puede ofrecer un reintento por página que distinga los errores temporales de una respuesta sin imágenes y evite repetir solicitudes en cada redibujado.

[Requisitos para consultar Kitsu](../lib/views/widgets/detail/anime_detail_view.dart#L101-L106) · [Registro del intento y respuesta recuperable](../lib/views/widgets/detail/anime_detail_view.dart#L164-L245) · [Reintento limitado a TMDB](../lib/views/widgets/detail/anime_detail_view.dart#L3195-L3203)

## Verificación

Pasaron 99 pruebas existentes. Se usaron cinco casos simulados adicionales para reproducir el comportamiento de la búsqueda, del historial, de la asociación TMDB, de las tarjetas y del reintento de Kitsu. La comprobación adicional del veto comparó dos resultados con la misma URL y metadatos idénticos salvo el ID. La revisión se hizo con datos controlados en Linux y no consultó los proveedores de la captura.

```sh
flutter test --no-pub --concurrency 1 \
  test/anime_detail_test.dart \
  test/detail_season_integration_test.dart \
  test/detail_release_presentation_test.dart \
  test/detail_metadata_identity_test.dart \
  test/episode_artwork_widgets_test.dart \
  test/kitsu_episode_artwork_test.dart \
  test/catalog_navigation_identity_test.dart \
  test/discover_grouping_test.dart \
  test/episode_crosswalk_catalog_test.dart \
  test/unified_episode_catalog_test.dart
```
