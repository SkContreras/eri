# Memoria del reproductor en Windows

## Alcance

La edición comunitaria usa media_kit_video 2.0.1. CMake aplica primero el parche de texturas y luego el de memoria a una copia privada del complemento. Conserva el contenido de la caché de Pub. El reproductor específico de la edición Store queda fuera de este cambio nativo.

El trabajador de video mantiene una sola petición de render pendiente. Al ampliar la superficie consulta el [presupuesto local de DXGI](https://learn.microsoft.com/en-us/windows/win32/api/dxgi1_4/ns-dxgi1_4-dxgi_query_video_memory_info) del adaptador que creó el dispositivo. Calcula dos texturas BGRA de cuatro bytes por píxel. El presupuesto puede cambiar y no incluye una garantía de que la reserva tenga éxito. Si el controlador desconoce el presupuesto, se intenta reservar. La creación inicial y la reducción de tamaño siguen disponibles.

Se conservan los recursos anteriores hasta obtener las dos texturas, una superficie EGL que se pueda activar y el registro de Flutter. Un rechazo conserva la generación anterior y permite reintentar el mismo tamaño después de un segundo, al recibir otro fotograma. Se vuelve a dibujar sobre la superficie anterior durante la espera. Anime4K comprueba el identificador exacto de esa textura antes de ampliar la espera. La resolución solicitada se confirma solo cuando la comunica el reproductor. Una textura ausente, un bloqueo real o la pérdida de dispositivo siguen sujetos a los mecanismos de recuperación.

En reproducción por software, el trabajador publica un fotograma completo. Cada lectura de Flutter conserva sus píxeles hasta [la devolución del búfer](https://api.flutter.dev/windows-embedder/external__texture__pixelbuffer_8cc_source.html). Se usan hasta tres bloques por generación, con las dimensiones reales limitadas a 1080p. El límite no incluye el decodificador, la caché del controlador, las imágenes de Flutter o las generaciones en retirada.

Cada cinco segundos el proceso de escritorio consulta la [memoria física y el margen de compromiso](https://learn.microsoft.com/en-us/windows/win32/api/sysinfoapi/ns-sysinfoapi-memorystatusex). Con menos del 5 % libre, hasta un umbral máximo de 1 GiB, o con menos de 512 MiB disponibles de compromiso, reduce la caché de imágenes, limpia las de catálogo y retira trabajadores ociosos. La recuperación exige el doble de margen y un periodo de estabilidad de 45 segundos. Se mantienen las preferencias de calidad del usuario.

## Reproducción local

1. Ejecuta las pruebas de Dart en Windows.

```powershell
flutter test test/windows_memory_test.dart test/global_resources_test.dart test/episode_anime4k_test.dart
```

2. Compila el proyecto de Windows en modo release. Compila también `tools/windows_graphics/native_memory_test.cpp` con C++17, los archivos `angle_surface_manager.cc` y `utils.cc` de la copia creada por CMake, las cabeceras de Flutter y ANGLE, sus bibliotecas EGL y GLESv2, y las bibliotecas de Windows para D3D11, DXGI y User32. Ejecuta el binario junto a las DLL de ANGLE. Se comprueban los límites de presupuesto, el préstamo de tres fotogramas, el rechazo de una sustitución, una excepción de asignación simulada al registrar la textura y el color leído desde D3D antes y después de la recuperación.

3. Para medir una reproducción, usa una **copia separada** de la aplicación con el punto de entrada `tools/windows_graphics/playback.dart` y un clip H.264 local, silencioso, de al menos 24 segundos llamado `test.mp4`. Compila `memory_probe.cpp` como DLL x64 junto a esa copia. Conserva el nombre `memory_probe.dll`. El programa de diagnóstico comprueba que ambos servicios de Vanguard están activos. Este requisito solo se aplica al diagnóstico de coexistencia.

```powershell
zig c++ -std=c++17 -shared -O2 memory_probe.cpp -ldxgi -lpsapi -o memory_probe.dll
.\sameeri.exe off --memory --textures --repeat --resize --hardware
.\sameeri.exe off --memory --textures --repeat --resize --compatibility
.\sameeri.exe balanced --memory --uhd --hardware --resize --covers
```

Guarda `playback.log` antes de la siguiente ejecución. La medición se realiza en bytes dentro del proceso. Compara máximos observados y muestras tras la liberación en condiciones equivalentes. DXGI puede exponer varias entradas para el mismo adaptador. No sumes esas entradas ni añadas la memoria compartida a los bytes privados. En equipos con memoria unificada, el segmento local puede corresponder a memoria del sistema. Una prueba breve no permite descartar fugas lentas o bloqueos intermitentes.
