# Memoria del reproductor en Windows

## Alcance

La edición comunitaria y la [compilación actual de Microsoft Store](../store/stage_store.py) usan `media_kit_video 2.0.1`. CMake aplica [los cambios de ANGLE y el canal](../windows/media_kit_video.patch) y [la gestión de la salida](../windows/media_kit_memory.patch) a una copia privada del complemento. La caché de Pub permanece intacta.

El [proyecto de demostración anterior](../store/build-legacy-library.ps1) usa [otro complemento](../third_party/media_kit_video_windows/README.md). Su reproductor en `lib/store/player.dart` omitía el adaptador de Windows al elegir el modo automático. Ahora consulta el adaptador de Flutter mediante `Sameeri.HasHardwareAdapter`. Cuando el adaptador es físico solicita D3D11 con `auto-copy`. Si la consulta falla o indica un adaptador de software, elige CPU. El complemento mantiene su propia alternativa si D3D11 no se inicializa.

El trabajador de video mantiene una sola petición de render pendiente. Al ampliar la superficie consulta el [presupuesto local de DXGI](https://learn.microsoft.com/en-us/windows/win32/api/dxgi1_4/ns-dxgi1_4-dxgi_query_video_memory_info) del adaptador que creó el dispositivo. Calcula dos texturas BGRA de cuatro bytes por píxel. El presupuesto puede cambiar y no incluye una garantía de que la reserva tenga éxito. Si el controlador desconoce el presupuesto, se intenta reservar. La creación inicial y la reducción de tamaño siguen disponibles.

## Sustitución de una textura

En el [motor de Flutter revisado](https://github.com/flutter/flutter/blob/ae9b586f34a8443573f82ef57c3bf914a908cbf7/engine/src/flutter/shell/platform/windows/external_texture_d3d.cc#L63-L117), el motor solicita el descriptor **antes** de intentar la importación. También puede llamar a `release_callback` después de un fallo y conservar el identificador. Por eso la entrega o la devolución del descriptor por sí sola no confirma la importación.

1. Se reserva una textura externa candidata sin sustituir el par que sigue reproduciendo el vídeo. El trabajador rellena la candidata de verde opaco y registra su identificador por separado.
2. [Flutter](../lib/services/media/windows_texture_probe.dart) usa ese registro en una escena fuera de pantalla de 1 × 1 y comprueba el píxel RGBA. La aplicación no lee el contenido del vídeo para esta prueba. La espera de Dart vence a los dos segundos. El código nativo rechaza respuestas posteriores a 2,5 segundos y cancela la solicitud si cambia el tamaño o se cierra el reproductor.
3. Solo tras validar ese registro, el trabajador prepara la superficie interna, activa EGL y copia el primer fotograma de mpv al mismo recurso externo. Si falla, recupera la superficie anterior. El identificador nuevo solo se publica para la reproducción tras reemplazar el color de prueba. El registro anterior se conserva hasta que Flutter consume vídeo de la nueva generación o se cierra la salida.
4. Cada reintento usa un registro nuevo. Un tamaño admite hasta cuatro intentos con esperas de uno, dos y cuatro segundos entre fallos. Un cambio de tamaño reinicia el contador. Solo el rechazo por presupuesto de DXGI marca `deferred`. Si falla la primera importación, el contexto GL sigue activo y se usa la salida de píxeles limitada a 1080p. Esta alternativa requiere una lectura por fotograma y tiene un coste adicional.

Al cerrar el reproductor se cancela primero la comprobación pendiente en el hilo de renderizado. La cancelación espera a que termine cualquier respuesta que ya esté poniendo trabajo en la cola. Después se desconecta la actualización de mpv y se vacía la cola antes de liberar los recursos. La [simulación](../tools/video_output/texture_transition_test.cc) entrega una respuesta justo al desconectar mpv y otra después del cierre.

## Estado de la salida

La función [`SameeriVideoOutputState`](../desktop/video_output_status.h) distingue un ID desconocido, una salida por software y una por GPU. En Windows el contador avanza cuando Flutter devuelve el descriptor de un fotograma producido después de la comprobación. En Linux avanza después del renderizado de mpv con la textura GL disponible y el contexto de Flutter restaurado. Es una señal de entrega al motor. La presentación física en el monitor requiere comprobar el equipo.

En Linux se excluyen los renderizadores por software identificados, como llvmpipe. Las actualizaciones de la salida por CPU se agrupan en una sola tarea pendiente de GTK con una referencia débil. Al cerrar, la tarea se descarta si el reproductor ya se liberó.

### Reproducción por software

mpv conserva la decodificación en CPU (`hwdec=no`), el renderizado `MPV_RENDER_API_TYPE_SW` y el límite previo de 1080p. En Windows, [Flutter carga un búfer de píxeles con TexImage2D en cada actualización](https://api.flutter.dev/windows-embedder/external__texture__pixelbuffer_8cc_source.html). Con esa ruta, en una Radeon RX 6700 XT el proceso seguía usando 411,57 MiB en el segmento no local de DXGI un minuto después de cerrar un clip de 1080p. La medición identifica la ruta afectada, sin distinguir qué componente interno conservaba las asignaciones.

El complemento obtiene el adaptador del compositor de Flutter en el hilo de la plataforma. Para presentar cada fotograma de CPU, el trabajador reutiliza un bloque de píxeles, una textura de transferencia y una textura compartida del mismo tamaño. Convierte RGB0 a BGRA opaco respetando el paso de cada fila y [envía la copia al otro dispositivo con Flush](https://learn.microsoft.com/en-us/windows/win32/api/d3d11/nf-d3d11-id3d11device-opensharedresource). Al cambiar de resolución o cerrar el video, el trabajador libera los recursos de transferencia. El registro de Flutter conserva la referencia a su textura exacta hasta que termina de retirarla.

Si el adaptador o el registro compartido no están disponibles, se conserva la entrega por búfer de píxeles. Si falla la copia durante la reproducción, se entrega el mismo fotograma por esa vía. Cada lectura de Flutter conserva sus píxeles hasta que devuelve el búfer, con hasta tres bloques por generación. Esta vía de respaldo puede presentar la retención original.

Cada cinco segundos el proceso de escritorio consulta la [memoria física y el margen de compromiso](https://learn.microsoft.com/en-us/windows/win32/api/sysinfoapi/ns-sysinfoapi-memorystatusex). Con menos del 5 % libre, hasta un umbral máximo de 1 GiB, o con menos de 512 MiB disponibles de compromiso, reduce la caché de imágenes, limpia las de catálogo y retira trabajadores ociosos. La recuperación exige el doble de margen y un periodo de estabilidad de 45 segundos. Se mantienen las preferencias de calidad del usuario.

## Pruebas portátiles en Linux

Con Flutter en la ruta, los paquetes resueltos y los archivos de desarrollo de GTK 3, libmpv y libepoxy disponibles, ejecuta la prueba desde la raíz con CMake, Git, pkg-config y Clang.

```sh
python3 tools/video_output/check.py --sanitize
```

El programa configura dos veces los parches en carpetas temporales, compila el complemento Linux y ejecuta [la cola real de GLib](../tools/video_output/linux_queue_test.cc) con mpv simulado. Para Windows compila el `VideoOutput` parcheado con las interfaces de Flutter y [sustitutos de ANGLE, Direct3D, mpv y el registro de texturas](../tools/video_output/texture_transition_test.cc). Incluye un descriptor devuelto sin importación, pérdida de la primera copia, respuestas tardías, cambio de ID, cancelación y límites de reintentos. La opción `--windows-only` ejecuta solo la simulación de Windows.

## Verificación pendiente en Windows

1. Ejecuta las pruebas de Dart en Windows.

```powershell
flutter test test/windows_memory_test.dart test/global_resources_test.dart test/windows_texture_probe_test.dart test/episode_anime4k_test.dart test/episode_render_mode_test.dart test/store/playback_test.dart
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

Guarda `playback.log` antes de la siguiente ejecución. Comprueba `texture`, `delivered`, `budgetLimited` y la resolución durante la reproducción. Prueba con un adaptador físico y con WARP, en pausa, con cambios de tamaño y al cerrar. Verifica que no aparece el color de prueba en pantalla. La medición se realiza en bytes dentro del proceso. Compara máximos observados y muestras tras la liberación en condiciones equivalentes. DXGI puede exponer varias entradas para el mismo adaptador. No sumes esas entradas ni añadas la memoria compartida a los bytes privados. En equipos con memoria unificada, el segmento local puede corresponder a memoria del sistema. Una prueba breve no permite descartar fugas lentas o bloqueos intermitentes.
