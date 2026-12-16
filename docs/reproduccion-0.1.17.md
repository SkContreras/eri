# Episodios y reproducción en Sameeri 0.1.17

Al abrir un episodio en el escritorio verás el vídeo junto al selector de capítulos. Debajo están las fuentes, el estado de reproducción, la información disponible y los comentarios de la comunidad cuando se conoce la identidad del episodio. Puedes entrar en pantalla completa y volver al mismo capítulo. Utiliza el ojo de la miniatura o **Marcar como visto** en la página del episodio para cambiar el estado.

## Fuentes y temporadas

El selector permite cambiar de extensión y de servidor. Cuando falla una opción, Eri prueba primero los enlaces que puede reproducir de forma nativa. Las alternativas web quedan al final. Solo se consideran las extensiones habilitadas que coincidan con el episodio y su edición. Si una fuente falla o hay dos destinos dudosos, puedes volver a elegir desde el selector.

Para dividir una numeración continua, Eri comprueba las relaciones entre entregas, los títulos, las fechas, la edición y el número de episodios. La correspondencia conserva el localizador de la fuente para reproducir y guardar el progreso. Los especiales, las numeraciones incompletas y las versiones dobladas no añaden temporadas por sí solos. Cuando la evidencia es insuficiente se conserva la lista del proveedor.

## AniSkip y avance automático

Encontrarás **AniSkip**, el salto automático de introducción y el avance durante los créditos en **Ajustes → Reproducción y lectura**. Los tres vienen activados inicialmente y respetan los cambios que guardes. Es posible conservar los botones de salto y desactivar los automatismos.

Al conocer la duración del vídeo, Eri consulta el [servicio público de AniSkip](https://api.aniskip.com/docs) con el identificador de MyAnimeList, el número de capítulo, los tipos de intervalo y la duración. Esta consulta se hace con un cliente separado de las cuentas y las fuentes. Los tiempos se validan contra el vídeo actual. Si el identificador es incierto, faltan marcas o los tiempos son incompatibles, el reproductor continúa sin inventar un salto.

- Al empezar la introducción puedes saltarla, dejar que pasen cinco segundos o cancelar la cuenta para escucharla.
- Cuando comienzan los créditos, **Capítulo siguiente** permite avanzar en el acto o esperar cinco segundos. Cancela para ver los créditos o la escena posterior. En el último episodio se evita el avance a un destino inexistente.
- Una pausa o la espera de datos detienen la cuenta. El cambio de capítulo descarta marcas y temporizadores anteriores. Se excluyen las sesiones compartidas del avance automático individual.
- Las funciones requieren que Eri controle la posición del vídeo en el reproductor nativo. Un reproductor web externo puede tener sus propios controles.

## Evaluación de mpv

Se mantuvo la sincronización normal por audio y se dejó el escalado de mayor coste para el modo de calidad. El perfil se puede consultar en [episode_buffer_policy.dart](../lib/services/media/episode_buffer_policy.dart). La interpolación y el filtro de bandas de color permanecen desactivados de forma predeterminada.

Se midió libmpv 0.42.0 en Linux, con OpenGL ES sobre Mesa Intel ADL-N y un vídeo sintético H.264 de ocho segundos a 24 000/1 001 fps, 640 × 360. Se usó audio nulo, decodificación por software y una superficie de renderizado fuera de pantalla. Cada configuración ordinaria tuvo dos pasadas. A partir del segundo 1 se registraron 167 muestras por pasada. Los tiempos incluyen la espera de mpv y la finalización del renderizado.

| Prueba | Salida | Desfase máximo de audio y vídeo | Percentil 95 del intervalo medido |
| --- | --- | ---: | ---: |
| Sincronización por audio | 1280 × 720 | 4,10 ms | 42,16–45,65 ms |
| `display-resample` | 1280 × 720 | 4,10 ms | 45,15–45,28 ms |
| `display-resample` con interpolación `oversample` | 1280 × 720 | 4,09 ms | 44,99–45,12 ms |
| Ampliación `spline36` | 1280 × 720 | 4,10 ms | 47,04–47,23 ms |
| Reducción `mitchell` con `correct-downscaling` | 480 × 270 | 4,09 ms | 42,04–44,81 ms |
| Ampliación y `deband`, una iteración, umbral 32 y grano 8 | 1280 × 720 | 4,09 ms | 45,43–49,34 ms |

En las pasadas ordinarias mpv registró cinco descartes de presentación y ninguno del decodificador. En esta superficie sin información de intercambio de pantalla, `display-sync-active` estuvo inactivo, incluso al solicitar interpolación. Una prueba adicional forzando 60 Hz produjo hasta 558 ms de desfase y 182 fotogramas fuera de tiempo. Por eso se evitó forzar la frecuencia. El resultado depende de la superficie de vídeo y no permite concluir cómo se vería la interpolación en un monitor con sincronización real. Tampoco mide el consumo de batería ni sustituye una comprobación visual en cada GPU.

[Opciones de vídeo de mpv](https://mpv.io/manual/stable/) · [Detalle, temporadas y música](anime-detail-music.md)
