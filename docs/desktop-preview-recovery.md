# Recuperación del reproductor integrado de Sameeri

En Windows y Linux, el modo seguro suspende YouTube integrado durante una sesión. Inicio y las fichas conservan las imágenes. El reproductor de episodios mantiene la resolución, los filtros y la aceleración elegidos. La ventana principal de Flutter sigue usando su renderizador habitual.

## Inicio y preferencias

- Para el primer arranque después de actualizar desde una versión anterior a esta protección, se puede iniciar con `sameeri.exe --safe-mode` en Windows o `./sameeri --safe-mode` en Linux. Un cierre anterior a la instalación de la protección no deja marcador.
- La aplicación bloquea un byte del archivo local `.desktop-session` al abrir el perfil. Un marcador pendiente activa el modo seguro. Si no puede bloquearlo, la sesión se protege sin borrar el marcador ajeno.
- Al cerrar normalmente, Sameeri espera la liberación de los reproductores y vacía el marcador. El siguiente arranque normal vuelve a usar los permisos guardados.
- En **Ajustes → General → Avances y sonido** se puede desactivar el reproductor de YouTube para las próximas sesiones. Cambiar el permiso durante la recuperación mantiene la protección hasta salir.

## Fallos durante el uso

El canal nativo `sameeri/preview_health` identifica cada aviso por controlador. En Windows, solo se carga el documento después de la confirmación de WebView2. Se evita confundir el identificador de textura con la disponibilidad del navegador. Linux conserva la confirmación de creación de WebKitGTK.

Una pérdida de dispositivo, un fallo de captura, la terminación de un proceso del navegador o el vencimiento de la espera de creación suspenden los nuevos intentos durante cinco minutos. El vencimiento permite que una selección posterior lo intente de nuevo. No se programa un reproductor en segundo plano. Los errores ordinarios de infraestructura conservan el límite de tres fallos.

Con el registro habilitado, buscar el evento `nativeFailure` dentro de `[Preview]`. El campo `stage` indica la operación. `hresult` identifica el código de Windows, `processReason` la causa o clase de terminación comunicada por el navegador y `timeout` el vencimiento de una espera. Estos eventos omiten URL, nombres de títulos y mensajes JavaScript. Un evento por sí solo no atribuye una incidencia de Windows a la aplicación.

## Verificación

1. Ejecutar `flutter test test/preview_error_recovery_test.dart test/home_media_preferences_test.dart test/youtube_preview_reuse_test.dart` y `node --test tools/youtube_preview_probe/bridge.test.cjs`.
2. Compilar las variantes de escritorio. CMake debe aplicar los parches a copias privadas de webview_core 1.1.0. Al actualizar el complemento, revisar los dos parches y las señales de importación y retirada de textura de Flutter.
3. En un equipo de prueba, arrancar en modo seguro, abrir Inicio y una ficha y comprobar que se conserva la portada sin crear un navegador. Reproducir un episodio y verificar el perfil elegido. Cerrar desde la interfaz.
4. En un arranque normal con permiso de YouTube, comprobar la aparición del avance, el sonido guardado y la pausa al ocultarlo. Redimensionar, minimizar, restaurar y cambiar a un episodio. Comprobar que no se superponen el audio del avance y el del episodio.
5. Comparar memoria gráfica, fotogramas perdidos y latencia con el mismo archivo, pantalla y perfil. Validar en Windows con GPU física y en Linux con X11 y Wayland. Las pruebas de compilación y los dobles de prueba no miden el rendimiento de esos controladores.
