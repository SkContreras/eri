# Descubrir: perfiles de rendimiento (H8)

El selector de Preferencias de Descubrir y el de Configuración de Inicio
comparten `SettingKey.homePerformanceProfile`. Cambiar uno cambia el otro.
No es necesario migrar los perfiles existentes. Equilibrado es el valor
predeterminado para una preferencia desconocida. La autorización de AniList
es independiente y no cambia al elegir un perfil.

| Recurso | Económico | Equilibrado | Cinematográfico |
| --- | ---: | ---: | ---: |
| Miniatura decodificada (máximo) | 256 × 384 | 320 × 512 | 384 × 576 |
| RGBA teórico por miniatura al máximo | 384 KiB | 640 KiB | 864 KiB |
| Paletas retenidas | 0 | 64 | 96 |
| Extracciones pendientes (incluida activa) | 0 | 12 | 32 |
| Extracciones simultáneas | 0 | 1 | 1 |
| Cache extent lógico del catálogo | 100 px | 220 px | 220 px |
| Zoom de interacción máximo | 1.00 | 1.028 | 1.04 |
| Transición ambiental | desactivada | 240 ms | 420 ms |
| Reflejos radiales del panel | 0 | 2 | 3 |
| Reflejos diagonales | 0 | 0 | 2 |

El modo económico conserva bordes, texto legible, respuesta de foco y selección,
pero no realiza muestreo de las imágenes, no pinta iluminación dinámica ni
sombras decorativas locales y no ejecuta las transiciones personalizadas.
Los otros modos reutilizan la miniatura visible y muestrean 32 × 48 píxeles;
no descargan una portada distinta para extraer colores.

La cuadrícula, los filtros, las fuentes, la navegación y los límites de resultados
del bloque F no cambian. Los topes de decodificación de F siguen vigentes fuera
del catálogo unificado; las imágenes de detalle no se reducen. Los tamaños
reales dependen del ancho de celda y DPR, y se agrupan en múltiplos de 64.
No se vacía la caché global de Flutter al cambiar de perfil; imágenes previamente
decodificadas pueden permanecer en ella hasta su expulsión normal.

La cola de paletas pertenece a Descubrir. Se libera cuando el catálogo deja
de estar activo (ciclo de vida de aplicación o TickerMode) y al elegir Económico.
Una lectura nativa iniciada puede terminar, pero no publica una paleta obsoleta
ni permite iniciar una segunda extracción simultánea. Al volver se reanuda
el procesamiento según el perfil actual. La opción de movimiento reducido
del sistema y el ajuste existente de animaciones cinematográficas desactivan
las transiciones personalizadas y el zoom; no desactivan los controles.
La decoración general de la ventana (fuera de Descubrir) conserva su propio
sistema de paletas.

## Validación y medición local

CI ejecuta las suites de Descubrir y cuatro capturas de referencia. Para medir
en un equipo real, ejecutar desde la raíz del repositorio (Linux, dependencias
nativas instaladas):

```sh
flutter pub get
flutter run -d linux --profile
```

En la misma ventana y con el mismo catálogo, comparar los tres perfiles
después de una carga inicial, con desplazamiento repetido y cambios rápidos
de foco. En DevTools Performance registrar los tiempos de UI y raster,
los fotogramas que exceden el presupuesto de refresco y la actividad de
memoria; observar RSS y GPU con las herramientas del sistema. Comparar también
una sesión caliente y una fría, separando el tiempo de red de la renderización.
No interpretar los presupuestos RGBA de la tabla como RSS ni VRAM total:
Flutter, cachés, texturas, imágenes retenidas, el compositor y el sistema
añaden otras asignaciones. Los resultados reales deben medirse en cada equipo.
