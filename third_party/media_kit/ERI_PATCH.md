# ERI: finalización de las destrucciones nativas pendientes

Esta copia procede del paquete **media_kit 1.2.6 publicado en pub.dev**.
SHA-256 del archivo original, coincidente con el antiguo `pubspec.lock` de ERI:

```text
ae9e79597500c7ad6083a3c7b7b7544ddabfceacce7ae5c9709b0ec16a5d6643
```

Se conservan `lib/`, los recursos de ejecución de `assets/`, la licencia MIT,
README, changelog y opciones de análisis. Se omiten las capturas promocionales,
el ejemplo y las pruebas de upstream. `UPSTREAM_SHA256SUMS` identifica cada
archivo copiado antes de aplicar los cambios. El pubspec desactiva publicación
y retira las referencias a las capturas omitidas; conserva versión y dependencias.
Se normalizan también dos espacios en blanco heredados en `lib/ffi/README.txt`
y `initializer_native_callable.dart`, sin cambios funcionales.

## Cambio funcional

En upstream, `NativePlayer.dispose()` detiene el reproductor y agenda
`mpv_terminate_destroy` cinco segundos después. El Future de `dispose()` no
incluye esa destrucción. ERI necesita esperar su finalización antes de detener
Flutter y regresar de `main`.

El parche registra el Future original de esa destrucción y expone
`MediaKit.waitForPendingDisposals()`. El coordinador de salida de ERI lo espera
después de cerrar la admisión y de esperar a todos los propietarios de Player.
Se conserva la espera de cinco segundos de upstream: no se acorta, se añade
otra espera fija ni se ejecuta la destrucción dos veces. La navegación normal
sigue recibiendo el Future original de `Player.dispose()`.

La nueva cola conserva fallos, espera todas las destrucciones pendientes y
también recoge las que se añadan mientras se está drenando. En web permanece
vacía. Esta API no detiene por sí sola el motor de Flutter.

`PlatformPlayer.dispose()` propaga los fallos de sus callbacks de liberación
después de esperar todos ellos. Upstream solo los imprimía y continuaba, lo que
podía ocultar un fallo al liberar los recursos del controlador de vídeo. ERI
cancela una salida normal si esa liberación falla; no considera cerrado ese
reproductor ni llega a la parada terminal del motor.

Archivos funcionales modificados o añadidos:

- `lib/src/player/native/player/real.dart`
- `lib/src/player/native/utils/native_disposal_queue.dart`
- `lib/src/media_kit.dart`
- `lib/src/player/platform_player.dart`

Las regresiones están en `test/native_disposal_queue_test.dart` del proyecto ERI.
Al actualizar media_kit, revisar si upstream ya ofrece un Future que incluya la
destrucción nativa; entonces se puede retirar este override.

## Integración de escritorio

En Windows, el cierre de la segunda sesión podía terminar el proceso con
`0xC0000005` incluso con el reproductor vacío. Se reprodujo con las dos
distribuciones probadas de libmpv. La destrucción en un isolate separado
completó la misma secuencia. La [comparación en Windows](https://github.com/SkContreras/eri/actions/runs/49043428082/job/150854976994)
recoge las cuatro variantes.

La versión de Windows transfiere únicamente la dirección del reproductor y
la ruta de la biblioteca después de desconectar los callbacks. Un bloqueo
propio serializa las destrucciones. La cola conserva el retraso original y
espera a que termine la llamada nativa en el isolate. Los fallos se propagan
sin intentar liberar dos veces el mismo recurso. Linux y Android conservan
su ruta de cierre. La regresión de Windows en
`test/episode_stream_native_test.dart` espera también las liberaciones de
sesiones consecutivas y superpuestas.

Las escrituras FFI liberan sus argumentos incluso si falla el envío. Las
solicitudes rechazadas se retiran de los mapas de respuestas y las opciones
de tipo `MPV_FORMAT_FLAG` reciben un entero de C. Los subtítulos de archivos
locales se abren con la ruta nativa y se preservan las URL remotas.
