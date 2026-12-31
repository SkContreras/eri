# Eri para teléfonos y tabletas Android

La variante `mobile` usa el identificador `com.skcontreras.eri`. Se instala por separado de JiruHub (`com.jiruhub.app`) y de Eri TV. No migra datos de esas apps.

## Compilar

Usa la versión de Flutter indicada en `.fvmrc`, JDK 17, Android SDK 36, NDK 28.2.13676358 y CMake 3.22.1. Ejecuta desde la raíz del repositorio.

```sh
flutter pub get --enforce-lockfile
flutter test --no-pub --flavor mobile test/eri_onboarding_test.dart test/episode_downloads_test.dart test/guarded_mp4_session_test.dart test/public_video_resolver_test.dart
flutter build apk --release --flavor mobile --no-pub
```

La APK universal se genera en `build/app/outputs/flutter-apk/app-mobile-release.apk`. Para generar una APK ARM64 de instalación directa con el mismo código de versión, usa el siguiente comando. Así se puede cambiar de paquete sin que Android interprete la APK universal como una versión anterior.

```sh
flutter build apk --release --flavor mobile --no-pub --target-platform=android-arm64 --split-per-abi --android-project-arg=force-version-code-ignoring-abi=true
```

## Firmar y comprobar

Para firmar durante la compilación, configura `KEYSTORE`, `KEY_ALIAS`, `KEYSTORE_PASSWORD` y `KEY_PASSWORD`, o usa el archivo ignorado `android/key.properties` con `storeFile`, `keyAlias`, `storePassword` y `keyPassword`. También puedes firmar el APK sin firma con `apksigner sign`. Guarda la clave y su contraseña fuera del repositorio. Las actualizaciones requieren la misma firma y un código de versión igual o mayor.

```sh
apksigner verify --verbose --print-certs Eri.apk
adb -s SERIAL install -r Eri.apk
adb -s SERIAL shell am start -W -n com.skcontreras.eri/com.jiruhub.app.MainActivity
```

Sustituye `Eri.apk` por la ruta al APK firmado y `SERIAL` por el identificador obtenido con `adb devices`. Comprueba el inicio en vertical, la navegación inferior, el menú Más y el regreso desde Ajustes.

La variante conserva el objetivo Android 9 (API 28) del proyecto por compatibilidad con BT Server. Esta configuración se usa para instalación directa. Antes de distribuir en Google Play, revisa el nivel de API de destino, las bibliotecas nativas y la firma de publicación.

## Páginas de memoria de 16 KB

La biblioteca ARM64 de Isar 3.1.0+1 incluida en el proyecto tiene segmentos ELF alineados a 4 KB. El cargador de Isar comprueba la versión del motor al abrir la base de datos. Una sustitución del binario por otro de versión diferente puede impedir el arranque. Para equipos de 16 KB queda pendiente validar una compilación compatible del motor y probar apertura, lectura y escritura. Consulta la [guía de Android sobre tamaños de página](https://developer.android.com/guide/practices/page-sizes).
