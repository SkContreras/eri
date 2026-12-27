# Cierre terminal de Flutter en Linux

Este cambio hace que los motores Flutter que aún viven al terminar
`g_application_run` ejecuten su cierre síncrono antes de que `main` retorne y
empiece la limpieza global de las bibliotecas del proceso. Usa el SDK publicado
de Flutter 3.50.4. No necesita reconstruir el motor ni accede a su handle privado.

## Problema que corrige

El cierre de Flutter para Linux desasocia las ventanas de `GtkApplication` y
llama a `g_application_quit`. Desasociar una ventana no destruye su `FlView`.
Por ello, el retorno de `g_application_run` por sí solo no garantiza que haya
terminado el hilo raster del motor. En el core analizado de ERI, el hilo principal
ya estaba en `exit` y en limpieza de Mesa mientras el hilo raster seguía dentro
de `glReadPixels`. También había trabajo de vídeo en otro hilo.

La corrección establece un orden de cierre. No identifica por sí sola el objeto
que produjo la dirección inválida `0x8b8` del core, ni demuestra que todo fallo
en Mesa tenga el mismo origen. La finalización de los reproductores de libmpv
se coordina aparte en la ruta asíncrona de salida de Dart, antes de responder
que la aplicación puede salir.

## Contrato de la implementación

1. Durante el funcionamiento, el registro mantiene únicamente `GWeakRef` de
   motores y vistas. No prolonga la vida de una ventana secundaria cerrada.
   El runner registra su vista al crearla; un observer público de
   `GtkWidget::realize` recoge también vistas creadas por plugins.
2. Una vez retornado `g_application_run`, `Prepare` obtiene referencias fuertes
   de los objetos que siguen vivos. La aplicación aún existe en ese instante.
3. `main` libera `MyApplication` para completar su limpieza ordinaria antes de
   entrar en la fase terminal.
4. `Finish` llama a `g_object_run_dispose` una sola vez por motor. En la revisión
   auditada, `FlEngine::dispose` ejecuta primero `FlutterEngineShutdown`; este
   desmonta el shell y une los hilos del motor antes de limpiar mensajería,
   registro de texturas y el resto del wrapper.
5. Las referencias fuertes del snapshot se conservan hasta la salida del
   proceso. Después de `Finish` no se itera un `GMainContext`, no se destruyen
   ventanas ni se liberan vistas. El sistema operativo recupera los wrappers
   detenidos al terminar el proceso.

El último punto es deliberado. La API pública del wrapper no permite separar
la parada del motor de la disposición completa de `FlEngine`. Después de esa
disposición, `FlView::dispose` todavía intentaría retirar la vista usando
estructuras del wrapper que ya se limpiaron. Por eso esta función **sólo sirve
para el final de `main`**: no es una API para detener y reiniciar un reproductor,
cerrar una ventana secundaria o sustituir una vista durante la ejecución.

No se invoca desde `delete-event`, un callback de método ni el signal
`GApplication::shutdown`: en esos puntos todavía puede haber código Flutter/GTK
en la pila que necesite el wrapper. Tampoco se espera a que el contador de
referencias llegue a cero; una tarea pendiente o una ventana desasociada puede
mantener el motor vivo después de que haya finalizado el bucle principal.

La función no cambia el modo de renderizado ni la selección EGL/GL. La variable
`LIBGL_ALWAYS_SOFTWARE` de la prueba que sigue se limita al entorno del fixture.
No se establece en ERI.

La ruta de salida de Dart debe haber terminado los productores externos antes
de llegar aquí. `g_object_run_dispose` no espera a que libmpv deje de usar un
registrador de texturas sólo porque otro hilo conserve una referencia GObject.
La espera de la destrucción real de los reproductores en ERI establece esa
precondición. La barrera nativa de este directorio une los hilos que pertenecen
a Flutter; no sustituye el cierre de libmpv u otros productores de plugins.

En Dart, `PlaybackShutdown` impide nuevas sesiones y espera las liberaciones de
episodios online, Descargas, música y previews, incluidas las iniciadas antes de
solicitar la salida. Después se espera `MediaKit.waitForPendingDisposals()`.
La copia local de [media_kit](../../third_party/media_kit/ERI_PATCH.md) conserva
la destrucción de mpv que upstream agenda a cinco segundos, pero permite esperar
su terminación real. Si falla la liberación de un productor, ERI cancela la
salida antes de entrar en la barrera nativa. No fuerza la destrucción de mpv si
el callback de su contexto de vídeo informó un fallo.

## Revisión del SDK y plugins

El contrato se comprobó en el engine
`9cd60c2018612c4602571f959abc20236181c996`, incluido en Flutter 3.50.4.

Al pasar de 3.50.1 a 3.50.4 se compararon los cinco archivos de Flutter enlazados
más abajo y los de `Shell`, `ThreadHost`, `EmbedderThreadHost`, el registrador de
texturas y el canal binario de Linux. Su contenido es idéntico en ambos motores.
Se conservan el orden de `Shutdown`, la retirada de vistas y la espera de los
hilos. El [ensayo de salida en X11](https://github.com/SkContreras/eri/actions/runs/52092179698/job/161073302866)
ejecutó el motor candidato antes de actualizar la revisión aceptada en el proyecto.

`linux/terminal_shutdown.cmake` comprueba `bin/internal/engine.version` y el
`bin/cache/engine.stamp` que selecciona los artefactos. Rechaza también
`--local-engine` y overrides de `FLUTTER_PREBUILT_ENGINE_VERSION` que no
coincidan. Detiene la compilación con una explicación si el SDK cambia.
No hay un fallback que
omita silenciosamente la parada. Al actualizar Flutter hay que revisar el
orden de disposición y ejecutar otra vez el fixture con el motor nuevo antes
de actualizar el hash aceptado. Un motor custom que cambie este wrapper requiere
integración y revisión explícitas, aunque conserve el mismo `engine.version`.
La comprobación de selección del SDK no es una verificación criptográfica de
una biblioteca reemplazada manualmente dentro de su caché.

En las versiones fijadas por `pubspec.lock`, los destructores de
`desktop_multi_window` 0.2.1 no destruyen sus `GtkWindow` al terminar el proceso;
su `WindowChannel` libera el canal. `window_manager` 0.3.9 libera CSS y título;
`media_kit_video` 2.0.1 no destruye la vista desde su dispose de plugin.
`webview_core` 1.1.0 limpia sus widgets WebKit durante el shutdown de la
mensajería, antes de que `FlEngine::dispose` borre la tabla de vistas y los
handlers del wrapper. Cambiar esos ciclos de vida exige revisar este contrato.
El fixture básico no sustituye una prueba de salida de ERI con esos plugins.

Fuentes primarias de la revisión:

- [FlPlatformHandler: desasociación de ventanas y quit](https://github.com/flutter/flutter/blob/9cd60c2018612c4602571f959abc20236181c996/engine/src/flutter/shell/platform/linux/fl_platform_handler.cc#L98-L148).
- [FlEngine: orden de dispose](https://github.com/flutter/flutter/blob/9cd60c2018612c4602571f959abc20236181c996/engine/src/flutter/shell/platform/linux/fl_engine.cc#L592-L639).
- [FlView: retirada de la vista en dispose](https://github.com/flutter/flutter/blob/9cd60c2018612c4602571f959abc20236181c996/engine/src/flutter/shell/platform/linux/fl_view.cc#L556-L593).
- [FlutterEngineDeinitialize/Shutdown](https://github.com/flutter/flutter/blob/9cd60c2018612c4602571f959abc20236181c996/engine/src/flutter/shell/platform/embedder/embedder.cc#L2695-L2726).
- [Destrucción de shell y thread host](https://github.com/flutter/flutter/blob/9cd60c2018612c4602571f959abc20236181c996/engine/src/flutter/shell/platform/embedder/embedder_engine.cc#L63-L105).
- [GObject: `g_object_run_dispose`](https://docs.gtk.org/gobject/method.Object.run_dispose.html).

## Pruebas del registro

Requieren un compilador C++14, CMake, Ninja, pkg-config y GLib/GObject de
desarrollo. Desde la raíz del repositorio:

```bash
cmake -S tools/linux_shutdown -B build/linux-shutdown-tests -G Ninja
cmake --build build/linux-shutdown-tests
ctest --test-dir build/linux-shutdown-tests --output-on-failure
```

Estas pruebas usan objetos GObject de prueba. Comprueban que no se retiene el
motor de una secundaria cerrada, que se deduplican motores compartidos, que
la fase terminal no puede empezar sin snapshot, que no se repite dispose ni se
acepta una llamada reentrante durante él, y
que éste termina antes de regresar sin despachar un idle pendiente. **No prueban
el motor Flutter, OpenGL, Mesa ni libmpv.**

## Fixture con Flutter real

Además del toolchain de Linux de Flutter se necesitan `xvfb`, `xauth`, `dbus`,
`at-spi2-core`, Mesa con renderizado por CPU y `ripgrep`. El script genera una aplicación temporal con
el SDK elegido, copia los mismos fuentes nativos que usa ERI y la compila en
release. No modifica el build de la aplicación principal.

```bash
FLUTTER_BIN=/ruta/flutter-3.50.4/bin/flutter \
  tools/linux_shutdown/run_fixture.sh /tmp/eri-shutdown-fixture
```

La carpeta de salida no debe contener ya un proyecto Flutter. El script define
las variables de CI y supresión de analytics, ejecuta el fixture bajo Xvfb
dentro de una sesión D-Bus propia y
guarda `shutdown.log` y `xvfb.log` junto al bundle. El fixture anima varios cuadros, solicita
una salida cancelable mediante el canal de plataforma y verifica que:

- el bucle de aplicación retorna después de desasociar sus ventanas;
- todavía hay hilos `io.flutter.rast`, `io.flutter.ui` o `io.flutter.io` antes de
  la barrera, reproduciendo la condición de vida que el parche debe resolver;
- después del dispose terminal no queda ninguno de esos hilos;
- no se despacha el idle encolado después de retornar el bucle;
- el proceso termina con código cero y sin errores críticos de GLib.

El registro de la vista del fixture depende del observer de `realize`, para
verificar la ruta que cubre vistas creadas fuera del runner principal.

La accesibilidad debe estar disponible también en este entorno sin escritorio.
El script elimina `NO_AT_BRIDGE` del entorno del fixture y mantiene
`G_DEBUG=fatal-criticals`. Flutter crea un `AtkPlug` durante la construcción de
`FlView`; con el bridge desactivado, `atk_plug_get_id` devuelve `NULL` y
`atk_socket_embed` emite un error crítico antes de que empiece el ensayo de
cierre. La sesión D-Bus y `at-spi2-core` permiten activar el bridge, sin ocultar
ese error ni reducir las comprobaciones del motor. Fuentes:
[construcción de FlView](https://github.com/flutter/flutter/blob/9cd60c2018612c4602571f959abc20236181c996/engine/src/flutter/shell/platform/linux/fl_view.cc#L681-L687),
[NO_AT_BRIDGE y su comprobación](https://github.com/GNOME/at-spi2-core/blob/AT_SPI2_CORE_2_52_0/atk-adaptor/bridge.c#L970-L985),
[contrato de atk_plug_get_id](https://github.com/GNOME/at-spi2-core/blob/AT_SPI2_CORE_2_52_0/atk/atkplug.c#L162-L191).

Xvfb con Mesa por CPU permite comprobar la barrera real de Flutter y el camino
OpenGL/X11. No reproduce el controlador Intel/Mesa de la captura original ni
valida la cadencia de vídeo. La comprobación final en el equipo afectado debe
ser una salida normal durante reproducción, verificando que termina la limpieza
de reproductores, aparecen los mensajes de parada nativa y el proceso sale sin
core. No hace falta repetir una matriz de tamaños o contadores de cuadros para
validar este cambio de cierre.

## Validación de ERI y del cambio en MediaKit

El workflow `verify-playback-shutdown.yml` ejecuta las regresiones de Dart, las
pruebas del registro, el fixture real con Xvfb, la compilación Linux release y
una prueba local de libmpv sin salida de audio ni vídeo. Esta última se activa
explícitamente:

```bash
CI=true ERI_NATIVE_SHUTDOWN_TEST=1 \
  flutter test --no-pub --reporter expanded test/native_player_shutdown_test.dart
```

Para comprobar el equipo donde ocurrió el core, usar el paquete release de la
revisión nueva y el mismo clip local. Cerrar la ventana normalmente durante la
reproducción; comprobar código de salida cero y los mensajes:

```text
Application exit: playback cleanup completed
ERI Linux shutdown: stopping ... Flutter engine(s)
ERI Linux shutdown: Flutter engines stopped before main returns
```

Los scripts de pruebas deben permitir al menos 15 segundos para este cierre
normal antes de considerarlo atascado. El plazo anterior de tres segundos no
alcanza para la destrucción que MediaKit ya programaba a cinco segundos; ERI
ahora espera que termine. El timeout del script no forma parte del parche ni
habilita que la aplicación omita una liberación pendiente. Un `SIGTERM` enviado
por el script antes de terminar esta secuencia no valida el cierre normal.

Comprobar primero el cierre con el episodio reproduciéndose, después al cerrar
inmediatamente tras abrirlo y durante una preview o música. Conservar el código
de salida y el log; si se produce otro core, conservar sus binarios y extraer
las pilas de todos los hilos. Este cambio no modifica los parámetros de mpv, la
geometría de ventana o la entrega habitual de fotogramas. La cadencia a 60 fps
continúa siendo una investigación separada.
