# Calidad adaptativa en el reproductor de escritorio

En Windows y Linux, abre **Ajustes → Avanzado → Vídeo y fuentes → Motor de vídeo → Anime4K**. Empieza con **Equilibrado** y vuelve a abrir el reproductor. Si tu equipo tiene una GPU dedicada, prueba **Alta calidad** con el mismo episodio. La preferencia se guarda por perfil y fija un máximo para cada sesión.

| Perfil | Restauración habitual | Ampliación máxima | Tratamiento de degradados |
| --- | --- | --- | --- |
| Desactivado (inicial) | Sin cambios | Sin cambios | Conserva los ajustes previos |
| Ligero | Restore S | Sin ampliación neuronal | Tramado ordenado |
| Equilibrado | Restore M o Soft M | CNN S hasta 2× | Tramado fruit y reducción suave de bandas |
| Alta calidad | Restore M o Soft M | CNN M hasta 2× | Tramado fruit y reducción suave de bandas |
| Ultra | Restore L o Soft M | CNN L hasta 2× | Tramado fruit y reducción suave de bandas |

La mejora funciona en el reproductor interno de episodios en línea y descargados de las ediciones de GitHub y Microsoft Store. El archivo, la calidad HLS, los subtítulos y el decodificador se conservan. Quedan fuera el navegador integrado, los reproductores externos, la reproducción por software, HDR con transferencia PQ o HLG, entradas superiores a 1080p o su equivalente vertical y sesiones que ya tienen shaders configurados.

## Tamaño de salida

Eri espera al primer fotograma y mide el área del reproductor en píxeles físicos. Tiene en cuenta el escalado de escritorio, la orientación, la proporción del vídeo, el recorte y la pantalla de la ventana. Al arrastrar los bordes espera 240 ms desde el último cambio de tamaño. La ficha del episodio sigue indicando la resolución original.

| Fuente | Área del vídeo en píxeles físicos | Resultado |
| --- | --- | --- |
| 1280 × 720 | 1280 × 720 en un monitor 4K | Restauración a 1280 × 720 |
| 1280 × 720 | 1536 × 864 | Restauración a 1280 × 720 |
| 1280 × 720 | 1920 × 1080 | Ampliación y reducción a 1920 × 1080 |
| 1920 × 1080 | 2560 × 1440 | Ampliación y reducción a 2560 × 1440 |
| 1920 × 1080 | 3840 × 2160 | Ampliación a 3840 × 2160 |

La ampliación neuronal requiere **más de 1,2× en ambos ejes** de la imagen visible y del plano codificado. Cuando se activa, el shader genera un intermedio 2×. mpv ajusta la textura final al espacio necesario. Eri comprueba el resultado con `video.rect` tras dar tiempo a que Flutter reciba la textura nueva. Al detener el episodio espera dimensiones válidas antes de volver a pedir cambios.

En Windows se conserva la composición con Skia y la gestión de recursos de Direct3D de [media_kit_video.patch](../windows/media_kit_video.patch).

## Selección de filtros

- Desde Equilibrado se carga Clamp Highlights antes de las redes neuronales para limitar los halos. Para 720p o menos se prioriza Soft M. En vídeos de mayor resolución se emplea Restore M o L.
- Si la pista ofrece resolución, tasa de bits de vídeo y frecuencia compatibles, Eri estima los bits por píxel y fotograma. Por debajo de 0,025 para AV1, HEVC o VP9 y de 0,04 para los demás códecs, usa Upscale Denoise S o M en una sola etapa. Sin ampliación elige Soft M. Son umbrales orientativos. La velocidad de descarga no interviene en esta decisión.
- Para el escalado convencional se usan Spline36 en Equilibrado y EWA LanczosSharp en Alta calidad y Ultra. Para reducir la imagen se emplean Mitchell o Catmull-Rom, con corrección de reducción. El color submuestreado se interpola con Spline36.
- El suavizado de bandas usa una pasada y radio 16. Se omite en los formatos detectados de 10 bits o más. El tramado espacial permanece activo y el temporal se desactiva.
- La sesión solicita únicamente las propiedades disponibles en su versión de mpv. Al retirar los filtros recupera los valores previos y respeta cambios posteriores de otros componentes.

## Protección de la reproducción

Los vídeos de 48 fps efectivos o más se limitan a Equilibrado. Por encima de 30,1 fps efectivos se limita Ultra a Alta calidad. El cálculo incluye la velocidad de reproducción.

Cada dos segundos se comprueba el reloj, el desfase de audio y los cuadros descartados. Si mpv ofrece los tiempos de las etapas de renderizado, se suman los promedios de `vo-passes/fresh` y se comparan con el tiempo disponible por fotograma. El objetivo del 70 % equivale a unos 29 ms a 24 fps o 11,7 ms a 60 fps. Es una estimación del tiempo de renderizado, no una lectura del porcentaje de uso de la GPU.

Tras dos intervalos seguidos por encima del presupuesto o con cuatro o más cuadros perdidos por intervalo, el reproductor reduce el perfil. Puede pasar de Ultra a Alta calidad, Equilibrado, Ligero y finalmente vídeo original. Los recortes por sobrecarga duran hasta cerrar el reproductor para evitar cambios repetitivos. Las pausas, las esperas de carga y los saltos grandes interrumpen el conteo.

La pérdida de aceleración, una textura rechazada, dos intervalos con el reloj detenido o un desfase sostenido de al menos 0,5 segundos devuelven la reproducción al vídeo original. Un aviso informa del cambio. La preferencia guardada se conserva.

## Verificación

Con la versión de Flutter fijada en `.fvmrc`, ejecuta desde la raíz del repositorio

```sh
flutter pub get --enforce-lockfile
flutter test --no-pub test/episode_anime4k_test.dart test/episode_render_mode_test.dart test/episode_player_initialization_test.dart test/settings_organization_test.dart
python3 -m unittest discover -s store -p test_desktop_msix.py
```

En Windows usa `flutter run -d windows --release` y en Linux `flutter run -d linux --release`. Compara el mismo fragmento con los filtros apagados, en Equilibrado y en Alta calidad. Observa degradados oscuros, líneas finas, subtítulos y paneos. Alterna 720p y 1080p, cambia de monitor y de escala de escritorio, entra y sal de pantalla completa y vuelve a Inicio. Repite con una descarga. Comprueba que no hay parpadeo al cerrar y que la interfaz responde. El registro `[Anime4K]` indica el perfil, el tipo de filtro y las dimensiones solicitadas.

Los diez shaders GLSL de [Anime4K de bloc97](https://github.com/bloc97/Anime4K/tree/7684e9586f8dcc738af08a1cdceb024cc184f426/glsl) conservan sus licencias MIT. Se empaquetan con la aplicación y se copian a una carpeta temporal bajo demanda una sola vez por sesión. Consulta también el [manual de mpv](https://mpv.io/manual/stable/#options-glsl-shaders).
