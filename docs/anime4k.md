# Anime4K para episodios de escritorio

En Windows y Linux, abre **Ajustes → Avanzado → Vídeo y fuentes → Motor de vídeo → Anime4K**. Empieza con **Equilibrado · 2×** y vuelve a abrir el reproductor. El cambio se guarda en el perfil. Usa renderizado Automático con una GPU compatible o selecciona Hardware. Si la reproducción se entrecorta, elige Ligero o Desactivado y vuelve a abrir el reproductor.

| Ajuste | Procesamiento de mpv | Salida con fuente 1080p |
| --- | --- | --- |
| Desactivado (inicial) | Sin cambios | 1920 × 1080 |
| Ligero | Restore CNN S | 1920 × 1080 |
| Equilibrado | Restore CNN M y Upscale CNN x2 S | 3840 × 2160 |
| Alta calidad | Restore CNN M y Upscale CNN x2 M | 3840 × 2160 |

Con una fuente 1280 × 720, ambos modos 2× piden una textura 2560 × 1440. La ficha del vídeo sigue mostrando la resolución original. La pantalla y el tamaño de la ventana determinan cuántos píxeles ves. La mejora se aplica al reproducir, sin modificar el archivo, la transmisión o la selección de calidad HLS.

## Alcance

- Funciona en el reproductor interno de episodios en línea y descargados de las ediciones de GitHub y Microsoft Store. Quedan fuera los reproductores externos y el navegador integrado.
- Anime4K viene desactivado. Se omiten los vídeos que superan 1920 × 1080 o su equivalente vertical, el renderizado por software y las sesiones que ya tienen shaders configurados en mpv.
- Eri conserva la configuración de decodificación. Como precaución exige también que mpv confirme un decodificador acelerado en `hwdec-current`. Si el códec se decodifica por CPU, la mejora permanece inactiva aunque la tarjeta pueda dibujar la imagen.
- Al iniciar la mejora, Eri copia los shaders incluidos en Flutter a una carpeta temporal exclusiva del reproductor. Los carga con `glsl-shaders` y elimina las copias al cerrar el reproductor. No descarga modelos de Internet.
- En los modos 2×, Eri ajusta la textura con `VideoController.setSize` y comprueba sus dimensiones reales en `video.rect`. El filtro necesita más de 1,2 veces el tamaño de entrada en ambos ejes. Si la textura no alcanza el tamaño solicitado tras el cambio de calidad, se recupera la salida original.
- Eri consulta `frame-drop-count` cada dos segundos. Si se pierden al menos cuatro cuadros en cada uno de dos intervalos consecutivos de reproducción normal, desactiva la mejora para esa sesión. Se descartan la muestra inicial, las pausas, las esperas de carga y los saltos grandes. La preferencia guardada se conserva.

## Comprobación

En el entorno de desarrollo de Eri, con la versión de Flutter fijada en `.fvmrc`, ejecuta desde la raíz del repositorio

```sh
flutter pub get --enforce-lockfile
flutter test --no-pub test/episode_anime4k_test.dart test/episode_render_mode_test.dart test/episode_player_initialization_test.dart test/settings_organization_test.dart
```

Para probar en Windows usa `flutter run -d windows --release` y en Linux usa `flutter run -d linux --release`. Compara el mismo clip con Anime4K desactivado y en Equilibrado. Comprueba la fluidez, los subtítulos, el cambio de calidad y el cierre. Al depurar, lee `video.rect.value` para el tamaño de la textura y `player.state.videoParams` para la fuente. La entrada de registro `[Anime4K]` muestra el modo solicitado.

## Procedencia

Los cuatro archivos GLSL de [Anime4K de bloc97](https://github.com/bloc97/Anime4K/tree/7684e9586f8dcc738af08a1cdceb024cc184f426/glsl) conservan sus cabeceras de licencia MIT. Se empaquetan con la aplicación. Consulta también el [manual de mpv](https://mpv.io/manual/stable/#options-glsl-shaders).
