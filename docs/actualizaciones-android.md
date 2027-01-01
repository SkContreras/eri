# Actualizaciones de Eri en Android

La edición móvil consulta la última versión estable de GitHub en `SkContreras/eri`. Una comprobación manual se inicia desde **Ajustes → Acerca de Eri → Comprobar**. Al iniciar, Eri respeta el ajuste de búsqueda de actualizaciones. La descarga automática es opcional y solo empieza en redes que Android clasifica como no medidas. Si está desactivada o la red es de uso medido, Eri muestra el tamaño y espera confirmación antes de descargar.

## Preparar una versión

Usa una etiqueta numérica como `v0.1.31`. La versión pública 0.1.31 utiliza el código 45. Para la siguiente versión pública usa un valor superior, por ejemplo `--build-number=46`, y firma el APK con la misma clave que la instalación previa. El instalador solo acepta una compilación con código superior.

| Edición | Identificador | Nombre del archivo para la etiqueta de ejemplo |
| --- | --- | --- |
| Móvil | `com.skcontreras.eri` | `Eri-0.1.31-Android.apk` |
| Prueba local | `com.skcontreras.eri.trial` | `Eri-0.1.31-Android-Prueba.apk` |

Genera la edición de prueba con `flutter build apk --release --flavor mobile --dart-define=ERI_READER_TRIAL=true`. Su versión lleva el sufijo `-prueba`. El APK de pruebas se mantiene local. Si no hay un archivo compatible en la publicación, el actualizador no sustituye una edición por otra. Android TV queda fuera de este flujo.

## BlueStacks

El APK móvil de producción solicita Skia con OpenGL ES mediante `mobileRelease/AndroidManifest.xml` para evitar el fallo de Vulkan en el emulador.

Para probar el perfil de desarrollo en BlueStacks Desktop con Android 16, compila con `flutter build apk --profile --flavor mobile --dart-define=ERI_READER_TRIAL=true --dart-define=ERI_BLUESTACKS=true --build-number=44`. Incrementa el código en las siguientes compilaciones. Este perfil activa OpenGL ES y reserva la barra de ventana del emulador. Conserva el paquete de prueba y requiere la misma firma para instalar encima.

Flutter ignora el backend solicitado en modo release y puede seleccionar Vulkan, que falla en el hilo de renderizado de BlueStacks. Firma el APK de perfil con la misma clave local de prueba antes de instalarlo. Comprueba que el APK contiene `io.flutter.embedding.android.ImpellerBackend` con valor `opengles`. Después de abrirlo, verifica en logcat que Flutter seleccionó OpenGL ES, que el proceso sigue activo y Flutter ha presentado la interfaz. El evento `OnActivityDisplayed` de BlueStacks también se puede emitir con la imagen inicial todavía en pantalla.

## Verificación

Eri descarga desde la ruta oficial de la etiqueta, compara el tamaño y el campo `digest` SHA-256 del archivo publicado y descarta toda descarga incompleta. Antes de entregar el archivo a Android comprueba el paquete, la versión, el código de compilación y los certificados de firma. El APK se comparte con permiso temporal de lectura desde un subdirectorio privado de la caché.

La primera vez, Android puede pedir permiso para instalar aplicaciones desde Eri. Al volver de Ajustes, Eri vuelve a comprobar el permiso. La instalación requiere la confirmación del sistema. Si se cancela, se conserva la versión actual y se puede volver a comprobar sin descargar de nuevo el mismo APK válido.

Para ejecutar las pruebas del selector de paquetes, las redirecciones y la verificación de descargas, usa `flutter test test/android_updater_test.dart`.
