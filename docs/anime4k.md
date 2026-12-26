# Anime4K para episodios de escritorio

En Windows y Linux, abre **Ajustes → Avanzado → Vídeo y fuentes → Motor de vídeo → Anime4K**. Empieza con **Equilibrado · hasta 2×** y vuelve a abrir el reproductor. El cambio se guarda en el perfil. Usa renderizado Automático con una GPU compatible o selecciona Hardware. Si la reproducción se entrecorta, elige Ligero o Desactivado y vuelve a abrir el reproductor.

| Ajuste | Procesamiento de mpv | Salida con fuente 1080p en pantalla 4K |
| --- | --- | --- |
| Desactivado (inicial) | Sin cambios | 1920 × 1080 |
| Ligero | Restore CNN S | 1920 × 1080 |
| Equilibrado | Restore CNN M y Upscale CNN x2 S | 3840 × 2160 |
| Alta calidad | Restore CNN M y Upscale CNN x2 M | 3840 × 2160 |

Equilibrado y Alta calidad conservan la proporción del vídeo y limitan la ampliación al tamaño físico del monitor y al doble de cada dimensión de la fuente. El cálculo usa la pantalla que contiene la ventana, incluso cuando el reproductor ocupa solo una parte. Eri vuelve a comprobar el tamaño durante la reproducción. La ficha del vídeo sigue mostrando la resolución original. El archivo, la transmisión y la selección de calidad HLS se conservan.

| Fuente | Pantalla 1080p | Pantalla 1440p | Pantalla 4K |
| --- | --- | --- | --- |
| 1280 × 720 | 1920 × 1080 | 2560 × 1440 | 2560 × 1440 |
| 1920 × 1080 | 1920 × 1080 con restauración o nitidez | 2560 × 1440 | 3840 × 2160 |

Upscale necesita **más de 1,2× en ambos ejes**. Cuando falta espacio o se desconoce la resolución de la pantalla, **Equilibrado** usa Restore CNN M y **Alta calidad** añade un filtro de nitidez a la resolución de origen. El filtro refuerza el contraste local de los contornos, limita los halos e ignora pequeñas variaciones de brillo. Si la imagen se ve demasiado marcada, prueba Equilibrado.

## Cómo comprobar el efecto

Mueve el ratón sobre el vídeo para ver el indicador junto al título. En las descargas está en la barra superior. El indicador sigue disponible cuando termina el aviso breve.

- **Desactivado** indica que se eligió reproducir sin Anime4K.
- **Preparando** indica que todavía falta confirmar la salida.
- **Restauración**, **Nitidez** o **Reescalado** indican la cadena de filtros cargada en mpv y la altura de la textura verificada en el reproductor. Por ejemplo, **Nitidez 1080p** conserva el tamaño de la imagen.
- **Sin aceleración**, **No disponible** o **Pausa por rendimiento** indican que la mejora está inactiva.

Para comparar, usa la misma fuente, el mismo fotograma y el mismo tamaño de ventana. Vuelve a abrir el episodio tras cambiar de modo.

## Alcance

- Funciona en el reproductor interno de episodios en línea y descargados de las ediciones de GitHub y Microsoft Store. Quedan fuera los reproductores externos y el navegador integrado.
- Anime4K viene desactivado. Se omiten los vídeos que superan 1920 × 1080 o su equivalente vertical, el renderizado por software y las sesiones que ya tienen shaders configurados en mpv.
- Eri conserva la configuración de decodificación. Como precaución exige también que mpv confirme un decodificador acelerado en `hwdec-current`. Si el códec se decodifica por CPU, la mejora permanece inactiva aunque la tarjeta pueda dibujar la imagen.
- Al iniciar la mejora, Eri copia los shaders incluidos en Flutter a una carpeta temporal exclusiva del reproductor. Los carga con `glsl-shaders` y elimina las copias al cerrar el reproductor. No descarga modelos de Internet.
- Eri ajusta la textura con `VideoController.setSize` y comprueba sus dimensiones reales en `video.rect`. Si la textura no alcanza el tamaño solicitado tras el cambio de calidad, se recupera la salida original. Al detener un episodio, Eri espera dimensiones válidas antes de pedir otro tamaño.
- En Windows con GPU física se mantiene el motor predeterminado de Flutter. Sin GPU física, la interfaz utiliza Skia. La aceleración de mpv se configura por separado. El ajuste nativo en [media_kit_video.patch](../windows/media_kit_video.patch) mantiene cada textura de Direct3D viva hasta que Flutter deja de usarla y realiza la copia en el hilo de vídeo.

## Cuándo se desactiva

Cada dos segundos, Eri comprueba si se repite alguno de estos síntomas durante dos intervalos consecutivos de reproducción normal.

- Se pierden al menos cuatro cuadros por intervalo según `frame-drop-count`.
- El reloj de reproducción permanece en la misma posición.
- El desfase entre audio y vídeo llega a 0,5 segundos o más en valor absoluto según `avsync`.

El reloj y el desfase se vigilan incluso si mpv no informa de los cuadros perdidos. Las pausas, las esperas de carga y los saltos grandes reinician el seguimiento. Ante un problema persistente o la pérdida de aceleración, la mejora se desactiva para esa sesión y el reproductor muestra un aviso. La preferencia guardada se conserva.

## Comprobación

En el entorno de desarrollo de Eri, con la versión de Flutter fijada en `.fvmrc`, ejecuta desde la raíz del repositorio

```sh
flutter pub get --enforce-lockfile
flutter test --no-pub test/episode_anime4k_test.dart test/anime4k_badge_test.dart test/episode_render_mode_test.dart test/episode_player_initialization_test.dart test/settings_organization_test.dart
```

Para probar en Windows usa `flutter run -d windows --release` y en Linux usa `flutter run -d linux --release`. Compara el mismo clip con Anime4K desactivado y en Equilibrado. Alterna vídeos 1080p y 720p varias veces, vuelve a Inicio y comprueba que el carrusel y los botones responden. Al depurar, lee `video.rect.value` para el tamaño de la textura y `player.state.videoParams` para la fuente. La entrada de registro `[Anime4K]` muestra el modo, la entrada y la salida solicitada.

## Procedencia

[Sameeri_Detail.glsl](../assets/anime4k/Sameeri_Detail.glsl) es el filtro de nitidez propio de Sameeri.

Los cuatro archivos GLSL de [Anime4K de bloc97](https://github.com/bloc97/Anime4K/tree/7684e9586f8dcc738af08a1cdceb024cc184f426/glsl) conservan sus cabeceras de licencia MIT. Se empaquetan con la aplicación. Consulta también el [manual de mpv](https://mpv.io/manual/stable/#options-glsl-shaders).
