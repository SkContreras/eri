# Revisión de Inicio de ERI

Código revisado en `fix/bugs-and-stability` sobre `eedbcf3376f5d43988a57fbea9a33e3a46095883`. Se siguieron los flujos de Continuar viendo, recomendaciones, estrenos, anuncios, tendencias y avances. Este informe documenta los hallazgos sin modificar el código de la aplicación.

## P1 · Continuar viendo puede abrir otra temporada

Al desaparecer la extensión original, `playableDestination` admite cualquier temporada de la misma serie. La temporada guardada solo se usa para ordenar los candidatos. Con un episodio de la segunda temporada y otra extensión que solo tiene la primera, Inicio abre la primera. Si la otra extensión sí tiene la segunda, puede abrir la ficha correcta, pero el intento de reanudar se descarta porque conserva la extensión y la URL originales.

La búsqueda de un reemplazo para el historial debería exigir el mismo ID de temporada. Solo debería reanudar en la otra fuente si el episodio y la edición se pueden verificar. Cuando falte evidencia, conviene dejar visible la ficha de la temporada guardada con un estado de disponibilidad explícito.

[Selección del destino](../lib/data/services/unified_catalog_store.dart#L166-L177) · [Tarjeta de historial](../lib/views/widgets/home/continue_watching.dart#L101-L119) · [Validación del intento](../lib/data/services/history_playback.dart#L132-L139)

## P2 · El destacado puede ignorar la fuente manual

El buscador de fuentes de Inicio filtra por la extensión elegida en modo manual. El destacado devuelve directamente la fuente guardada si su paquete sigue entre los habilitados. Ese caso puede ocurrir desde la primera carga, porque el plan llena la caché con fichas locales cuyo ID coincide. Para ti también abre fichas locales sin pasar por el filtro del modo manual.

Con A y B habilitadas, una ficha local guardada en A y el modo manual configurado en B, esas rutas pueden abrir A. Aplicar la política al abrir, incluyendo los destinos guardados, permite respetar la selección actual y compartir el mismo criterio entre las rutas de Inicio.

[Fuente del destacado](../lib/views/widgets/home/streaming_home.dart#L211-L219) · [Carga de fuentes locales](../lib/data/services/home_recommendation_service.dart#L719-L728) · [Ruta de Para ti](../lib/views/widgets/home/streaming_home.dart#L790-L803) · [Filtro manual](../lib/data/services/home_recommendation_sources.dart#L164-L176)

## P2 · Inicio pierde el ID de la obra al pasar a Descubrir

Si el destacado o una recomendación con ID de AniList no consigue confirmar una fuente, abre Descubrir enviando únicamente el título visible. El buscador acepta el tipo de contenido y el ID preferido para priorizar coincidencias de la obra exacta. Omitir esos datos deja una búsqueda textual en el filtro vigente. Dos temporadas que comparten un alias pueden producir una ficha distinta a la que el usuario eligió.

La navegación de respaldo debería conservar el ID cuando exista y solicitar el filtro de anime. El buscador puede seguir mostrando otras coincidencias cuando ninguna corresponda al ID.

[Salida de Inicio](../lib/views/widgets/home/streaming_home.dart#L252-L275) · [Parámetros de Descubrir](../lib/router/router.dart#L80-L84) · [Selección de coincidencias](../lib/views/pages/search/unified_catalog.dart#L170-L182)

## P3 · Se pierde la actualización del catálogo si coincide con otra carga

La renovación de Inicio pide actualizar el catálogo, pero el controlador descarta la solicitud si hay una carga en curso. Si la petición anterior termina con datos vigentes, la próxima actualización se programa para una hora después. Se pueden renovar las recomendaciones dejando el catálogo tal como estaba.

Basta con conservar una petición manual pendiente y ejecutarla una vez al terminar la carga, si el catálogo sigue habilitado.

[Llamada desde Inicio](../lib/views/widgets/home/streaming_home.dart#L575-L584) · [Control de carga y próxima actualización](../lib/controllers/home_catalog_controller.dart#L32-L53)

## Verificación

Se ejecutaron 60 pruebas existentes de catálogo, recomendaciones, historial, navegación desde Continuar viendo y estado de los avances.

```sh
flutter test --no-pub --concurrency 1 \
  test/home_catalog_controller_test.dart \
  test/home_recommendation_sources_test.dart \
  test/home_robustness_test.dart \
  test/continue_watching_test.dart \
  test/history_playback_test.dart \
  test/featured_media_state_test.dart \
  test/home_recommendation_service_test.dart
```

Las comprobaciones aisladas usaron extensiones y datos de prueba. Se verificaron el salto de temporada y el descarte del intento de reanudar, la restricción del buscador de fuentes en modo manual y la pérdida de la petición manual al completar una carga previa. El acceso directo a fuentes guardadas y la pérdida del ID al entrar en Descubrir se comprobaron siguiendo las llamadas en el código.
