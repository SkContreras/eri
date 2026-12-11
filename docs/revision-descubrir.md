# Revisión de Buscar y Descubrir

Código revisado en `fix/bugs-and-stability` sobre `2f6a4cb1f501715cf70c613ac888fcd2869a5653`. La revisión cubre las consultas, los filtros, la paginación y la apertura de fichas desde el catálogo unificado y la vista por fuente.

## P1 · Una segunda búsqueda borra los resultados de la primera

Cada pantalla registra `SearchPageController` con la misma clave de GetX. Si se abre otra pantalla de Buscar mediante una ruta apilada, ambas usan el mismo controlador. La nueva consulta reemplaza la anterior. Al volver atrás, la segunda pantalla llama a `pause()`, que cancela las solicitudes y borra los resultados compartidos. El campo de texto de la primera pantalla conserva su texto anterior, mientras que el controlador conserva la segunda consulta y queda con el catálogo vacío.

Se reprodujo abriendo «Anterior», consultando «Relacionada» en una segunda pantalla y regresando. En la prueba de widgets, el cierre también disparó una aserción de Flutter al notificar a la pantalla anterior mientras se desmontaba la segunda. La búsqueda, los resultados y las cancelaciones deben pertenecer a la ruta que los creó. Una ruta que navega desde una ficha relacionada puede generar este flujo.

[Registro del controlador y texto de la consulta](../lib/views/pages/search/search_page.dart#L54-L70) · [Cierre de la pantalla](../lib/views/pages/search/search_page.dart#L101-L109) · [Borrado de la consulta activa](../lib/controllers/search_controller.dart#L53-L58) · [Ruta desde una ficha relacionada](../lib/data/services/detail_work_navigation.dart#L34-L51)

## P2 · El filtro local elimina coincidencias que la fuente ya filtró

El controlador registra qué condiciones aceptó la fuente en `nativeApplied`. El catálogo aplica después el género y el año a todas las fichas usando únicamente sus metadatos. Una fuente que filtró por Fantasía y 2024 puede devolver una ficha con título y URL, sin género ni fecha propios. La búsqueda informa que aplicó los dos filtros nativos y la ficha desaparece.

Se reprodujo con una ficha válida sin metadatos y ambos filtros nativos activos. La proyección necesita conservar qué condiciones se aplicaron a cada resultado. El filtro local sigue siendo necesario para las condiciones que la fuente no pudo aplicar y para resolver evidencia contradictoria.

[Aplicación del filtro en la fuente](../lib/controllers/search_controller.dart#L194-L212) · [Metadatos asignados a cada ficha](../lib/views/pages/search/catalog_results.dart#L125-L138) · [Selección local](../lib/views/pages/search/catalog_results.dart#L200-L205) · [Indicador de filtros nativos](../lib/views/pages/search/unified_catalog.dart#L548-L562)

## P2 · El modo manual permite que el catálogo elija otra fuente

Al abrir desde el catálogo unificado, `manual` agrega la misma bonificación que `favorite`. Si la extensión configurada está ausente, todas las demás siguen siendo elegibles y se abre la mejor puntuada. Esto también ocurre cuando está disponible la obra, pero la fuente elegida no tiene la temporada exacta que está priorizando la búsqueda.

Se reprodujo configurando una fuente ausente en modo manual y pulsando una tarjeta disponible únicamente en otra. La apertura automática debe limitar sus candidatos a la fuente elegida y mostrar disponibilidad si esa fuente no tiene el título. La navegación por una fuente elegida explícitamente en «Por fuente» puede conservar su comportamiento.

[Selección y puntaje de candidatos](../lib/views/pages/search/unified_catalog.dart#L170-L206) · [Comportamiento estricto documentado](unified-seasons.md#L104)

## P2 · Una fuente lenta bloquea las páginas de las demás

La primera página de una fuente rápida puede verse enseguida, pero «Cargar más» permanece deshabilitado hasta que termina la búsqueda de todas las fuentes. El controlador repite la misma condición global para cargar la siguiente página o reintentar un fallo. Así, una extensión pendiente bloquea la navegación del resto aunque sus resultados y cursores sean independientes.

Se reprodujo con dos fuentes simuladas. La rápida solo pudo pedir la segunda página después de que la lenta completó la primera. La interfaz y el controlador pueden habilitar la carga para fuentes que estén listas. El límite de solicitudes simultáneas del planificador ya evita saturar el trabajo.

[Condición global del controlador](../lib/controllers/search_controller.dart#L149-L160) · [Botón de paginación](../lib/views/pages/search/unified_catalog.dart#L651-L654) · [Límites del planificador](../lib/data/services/discover_request_scheduler.dart#L60-L67)

## P2 · Algunas entradas pierden el ID y el tipo de la obra al abrir Buscar

La lista de AniList dispone del ID de la obra y sabe si es anime o manga. Sus tarjetas navegan a Buscar sin parámetros y escriben solo el título sobre el controlador compartido. También se pierde el ID al buscar desde una ficha relacionada cuya fuente no se pudo confirmar. El resultado queda sujeto al último tipo seleccionado. Una entrada de anime puede terminar buscando únicamente en manga o aparecer mezclada con obras homónimas.

Las rutas deberían transportar el título, el ID y el tipo de la obra. La navegación desde Favoritos ya conserva el ID y el tipo para sus entradas de anime. El enrutador tendría que aceptar también el tipo manga para las entradas correspondientes.

[Datos que devuelve la lista de AniList](../lib/data/providers/anilist_provider.dart#L198-L213) · [Entrada desde la lista](../lib/views/widgets/anilist_horizontal_list.dart#L30-L57) · [Ficha relacionada](../lib/data/services/detail_work_navigation.dart#L34-L51) · [Ruta que conserva el ID](../lib/views/pages/favorites_page.dart#L88-L107)

## P3 · Abrir una fuente espera sus filtros aunque la búsqueda no tenga ninguno

La vista individual espera `createFilter()` antes de ejecutar la primera búsqueda. Hace esa consulta también cuando no se recibió ningún filtro y la extensión es antigua. Si la consulta opcional tarda, no se solicita la primera página hasta que termine o expire. La vista unificada ya admite consultar la primera página antes de pedir el esquema opcional.

Para una entrada sin filtros iniciales, la primera página puede cargarse antes de consultar el esquema. La validación previa sí tiene sentido cuando la navegación trae valores de filtro de esa fuente.

[Inicialización de la vista individual](../lib/views/pages/search/extension_searcher_page.dart#L115-L147) · [Bloqueo de la carga durante la inicialización](../lib/views/pages/search/extension_searcher_page.dart#L163-L202) · [Consulta de filtros en segundo plano en la vista unificada](../lib/controllers/search_controller.dart#L218-L234)

## Verificación

Pasaron 96 pruebas del repositorio en diez archivos de Descubrir, identidad y navegación.

```sh
flutter test --no-pub --concurrency 1 \
  test/discover_catalog_test.dart \
  test/discover_concurrency_test.dart \
  test/discover_filters_test.dart \
  test/discover_grouping_test.dart \
  test/discover_identity_test.dart \
  test/discover_pagination_test.dart \
  test/discover_performance_test.dart \
  test/discover_security_test.dart \
  test/discover_toolbar_test.dart \
  test/catalog_navigation_identity_test.dart
```

Se reprodujeron cuatro fallos con pantallas, fuentes y datos simulados. Las omisiones de los parámetros al navegar y la espera del esquema en la vista por fuente se verificaron en el código.
