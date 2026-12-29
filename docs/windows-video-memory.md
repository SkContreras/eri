# Memoria del reproductor en Windows

## Alcance

La edición comunitaria usa media_kit_video 2.0.1. CMake aplica primero el parche de texturas y luego el de memoria a una copia privada del complemento. Conserva el contenido de la caché de Pub. El reproductor específico de la edición Store queda fuera de este cambio nativo.

El trabajador de video mantiene una sola petición de render pendiente. Al ampliar la superficie consulta el [presupuesto local de DXGI](https://learn.microsoft.com/en-us/windows/win32/api/dxgi1_4/ns-dxgi1_4-dxgi_query_video_memory_info) del adaptador que creó el dispositivo. Calcula dos texturas BGRA de cuatro bytes por píxel. El presupuesto puede cambiar y no incluye una garantía de que la reserva tenga éxito. Si el controlador desconoce el presupuesto, se intenta reservar. La creación inicial y la reducción de tamaño siguen disponibles.

Se conservan los recursos anteriores hasta obtener las dos texturas, una superficie EGL que se pueda activar y el registro de Flutter. Un rechazo conserva la generación anterior y permite reintentar el mismo tamaño después de un segundo, al recibir otro fotograma. Se vuelve a dibujar sobre la superficie anterior durante la espera. Anime4K comprueba el identificador exacto de esa textura antes de ampliar la espera. La resolución solicitada se confirma solo cuando la comunica el reproductor. Una textura ausente, un bloqueo real o la pérdida de dispositivo siguen sujetos a los mecanismos de recuperación.

### Reproducción por software

mpv conserva la decodificación en CPU (`hwdec=no`), el renderizado `MPV_RENDER_API_TYPE_SW` y el límite previo de 1080p. En Windows, [Flutter carga un búfer de píxeles con TexImage2D en cada actualización](https://api.flutter.dev/windows-embedder/external__texture__pixelbuffer_8cc_source.html). Con esa ruta, en una Radeon RX 6700 XT el proceso seguía usando 411,57 MiB en el segmento no local de DXGI un minuto después de cerrar un clip de 1080p. La medición identifica la ruta afectada, sin distinguir qué componente interno conservaba las asignaciones.

El complemento obtiene el adaptador del compositor de Flutter en el hilo de la plataforma. Para presentar cada fotograma de CPU, el trabajador reutiliza un bloque de píxeles, una textura de transferencia y una textura compartida del mismo tamaño. Convierte RGB0 a BGRA opaco respetando el paso de cada fila y [envía la copia al otro dispositivo con Flush](https://learn.microsoft.com/en-us/windows/win32/api/d3d11/nf-d3d11-id3d11device-opensharedresource). Al cambiar de resolución o cerrar el video, el trabajador libera los recursos de transferencia. El registro de Flutter conserva la referencia a su textura exacta hasta que termina de retirarla.

Si el adaptador o el registro compartido no están disponibles, se conserva la entrega por búfer de píxeles. Si falla la copia durante la reproducción, se entrega el mismo fotograma por esa vía. Cada lectura de Flutter conserva sus píxeles hasta que devuelve el búfer, con hasta tres bloques por generación. Esta vía de respaldo puede presentar la retención original.

Cada cinco segundos el proceso de escritorio consulta la [memoria física y el margen de compromiso](https://learn.microsoft.com/en-us/windows/win32/api/sysinfoapi/ns-sysinfoapi-memorystatusex). Con menos del 5 % libre, hasta un umbral máximo de 1 GiB, o con menos de 512 MiB disponibles de compromiso, reduce la caché de imágenes, limpia las de catálogo y retira trabajadores ociosos. La recuperación exige el doble de margen y un periodo de estabilidad de 45 segundos. Se mantienen las preferencias de calidad del usuario.

## Reproducción local

1. Ejecuta las pruebas de Dart en Windows.

```powershell
flutter test test/windows_memory_test.dart test/global_resources_test.dart test/episode_anime4k_test.dart
```

2. Compila el proyecto de Windows en modo release. Compila también `tools/windows_graphics/native_memory_test.cpp` con C++17, los archivos `angle_surface_manager.cc` y `utils.cc` de la copia creada por CMake, las cabeceras de Flutter y ANGLE, sus bibliotecas EGL y GLESv2, y las bibliotecas de Windows para D3D11, DXGI y User32. Ejecuta el binario junto a las DLL de ANGLE. Se comprueban los límites de presupuesto, el préstamo de tres fotogramas, el rechazo de una sustitución, una excepción de asignación simulada al registrar la textura y el color leído desde D3D antes y después de la recuperación.

   La prueba de transferencia escribe 64 fotogramas de 19 × 7 en la misma textura. Otro dispositivo la abre después de cambiar de tamaño y destruir el productor. Se comprueban el primer y el último píxel, el orden de los canales y la opacidad.

3. Para medir una reproducción, usa una **copia separada** de la aplicación con el punto de entrada `tools/windows_graphics/playback.dart` y un clip H.264 local, silencioso, de al menos 24 segundos llamado `test.mp4`. Compila `memory_probe.cpp` como DLL x64 junto a esa copia. Conserva el nombre `memory_probe.dll`. Guarda `playback.log` después de cada ejecución.

   El modo `--software` selecciona la opción Software del perfil temporal y registra el estado de los servicios de Riot. Comprueba `hw=no`, el tamaño de la superficie, los descartes y las muestras `start`, `released` y `rest60s`. La aplicación permanece abierta durante las seis muestras de reposo. Repite con la DLL anterior en la misma copia para comparar.

```powershell
zig c++ -std=c++17 -shared -O2 memory_probe.cpp -ldxgi -lpsapi -o memory_probe.dll
.\sameeri.exe off --software --memory --long --observe-rest
python check_software_memory.py playback.log --gpu 0 --max-extra-mib 32
.\sameeri.exe off --software --memory --textures --repeat --resize
```

   Copia `tools/windows_graphics/check_software_memory.py` junto al registro. El ejemplo admite hasta 32 MiB adicionales frente al inicio en cada muestra de reposo. Es una tolerancia de prueba que se puede ajustar para el adaptador elegido. Si el contador no está disponible o la reproducción no aumenta su valor, el verificador informa que faltan datos. Elige el índice de GPU que corresponda a la presentación del video.

4. Para comprobar la imagen compuesta, prepara otro `test.mp4` en un directorio de prueba vacío. El diagnóstico lee el centro de los cuatro cuadrantes desde Flutter. Una pantalla negra, un intercambio entre rojo y azul o una inversión vertical hacen fallar la prueba.

```powershell
ffmpeg -f lavfi -i "color=red:s=1920x1080:r=24,drawbox=x=960:y=0:w=960:h=540:c=lime:t=fill,drawbox=x=0:y=540:w=960:h=540:c=blue:t=fill,drawbox=x=960:y=540:w=960:h=540:c=white:t=fill" -t 26 -c:v libx264 -pix_fmt yuv420p -an test.mp4
.\sameeri.exe off --software --check-colors
.\sameeri.exe off --software --check-colors --skia
```

5. Las pruebas de coexistencia requieren ambos servicios de Vanguard activos. Usa de nuevo el clip de movimiento.

```powershell
.\sameeri.exe off --memory --textures --repeat --resize --hardware
.\sameeri.exe off --memory --textures --repeat --resize --compatibility
.\sameeri.exe balanced --memory --uhd --hardware --resize --covers
```

Guarda `playback.log` antes de la siguiente ejecución. La medición se realiza en bytes dentro del proceso. Compara máximos observados y muestras tras la liberación en condiciones equivalentes. DXGI puede exponer varias entradas para el mismo adaptador. No sumes esas entradas ni añadas la memoria compartida a los bytes privados. En equipos con memoria unificada, el segmento local puede corresponder a memoria del sistema. Una prueba breve no permite descartar fugas lentas o bloqueos intermitentes.
