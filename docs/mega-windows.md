# MEGA en Eri para Windows x64

Compilar desde la raíz del proyecto en PowerShell con las herramientas de Flutter
para Windows, Visual Studio 2022 con C++, Git y CMake.

    ./scripts/build-windows.ps1 -WithMega

El script obtiene el SDK de meganz/sdk y la revisión de vcpkg fijada por ese
SDK. El ZIP de escritorio incluye eri-mega.exe y los avisos de licencia.
El flujo MEGA Windows x64 solo compila el componente. Para probar ese componente
con una compilación de esta rama, se extrae junto al ejecutable de Eri.
La edición de la Store y Android quedan fuera de esta prueba.

El constructor de MegaApi en la revisión c9b4bb1648595a27a566f0854694332bca58dd78
ignora appKey. No se configura una cuenta ni una clave de aplicación.
Cada enlace público debe incluir la clave del archivo. Se respetan los límites
del servicio. Si falta el componente o el archivo resulta inaccesible, queda
disponible la web. Los enlaces de carpetas no son compatibles.

## Verificación

    dart test/mega_session_check.dart
    flutter test test/server_choices_test.dart
    node tools/extensions/build_native.mjs --check
    node --test test/native_extractors.test.cjs

La primera prueba simula el SDK y comprueba las solicitudes parciales,
el aislamiento de cabeceras, el rechazo de destinos externos y el cierre.
Para validar el flujo completo con un video propio, elegir MEGA en el selector,
avanzar hasta un punto sin cargar, cambiar de episodio y comprobar que se
cierra el proceso anterior. Repetir sin el componente para probar la web.
No incluir enlaces completos ni claves de archivos en informes.

Para la prueba de decodificación en Windows, poner ffmpeg en PATH,
FLUTTER_ROOT en la raíz del SDK de Flutter y ERI_TEST_LIBMPV en la ruta
absoluta a libmpv-2.dll de la compilación. En una sesión de PowerShell ejecutar

    $env:ERI_NATIVE_OFFLINE_TEST='1'
    flutter test --no-pub test/mega_native_test.dart

Esta prueba usa el reproductor real con un archivo generado y un proceso
simulado en lugar del servicio remoto.
