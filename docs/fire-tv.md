# Eri TV en Fire TV

Esta variante parte de [Eri](https://github.com/SkContreras/eri) 0.1.20 (`af926a7`). Aparece como **Eri TV** y usa el identificador `com.skcontreras.eri.tv`. Mantiene tus favoritos, ajustes e historial en la TV. No necesita la laptop para arrancar.

## Mando

| En pantalla | Botones |
| --- | --- |
| Barra superior | Izquierda y derecha mueven el borde blanco. OK o abajo abre la sección señalada. |
| Inicio | Abajo entra en las opciones. Usa las flechas para recorrer los botones y las filas de títulos. |
| Buscar | OK abre el teclado. Abajo lleva a **Buscar** y arriba al texto. En la primera columna de resultados, izquierda vuelve al buscador o a **Volver** si abriste un catálogo aparte. Al final de los resultados, baja para cargar más si la fuente ofrece otra página. |
| Dentro de una sección | Arriba desde la primera fila vuelve a la barra. Izquierda y derecha recorren cada fila. OK activa el botón resaltado. |
| Ficha del título | Desde un episodio, izquierda lleva a la ficha con **Volver**, **Continuar** y **Guardar**. Derecha desde la ficha vuelve a la lista. Derecha desde un episodio lleva a los controles de grupo y orden. |
| Video a pantalla completa | OK reproduce o pausa. Izquierda y derecha saltan 10 segundos. Abajo enfoca reproducción y otra pulsación de abajo enfoca **Calidad**. Arriba permite acceder a los saltos de introducción o créditos cuando aparecen. |
| Controles del video | La primera fila permite volver a la ficha, cambiar de episodio, saltar 10 segundos o pausar. La segunda contiene **Episodios**, **Servidores**, **Audio**, **Calidad**, **Subtítulos** y **Ajustes**. Usa las flechas para moverte y OK para elegir. Sube por encima de la primera fila visible para volver al video. |
| Panel lateral | Arriba y abajo recorren las opciones. Izquierda sale del panel o retrocede un nivel. En **Ajustes**, derecha abre los valores y OK confirma. Al cerrar el panel se recupera el botón de origen. |

El catálogo de Inicio es opcional. **Activar catálogo** abre una confirmación para consultar AniList. En **Fuentes** puedes activar o desactivar las extensiones de video incluidas. La sección **Buscar** espera a que escribas o elijas una fuente. Al abrir un título, el mando se sitúa en la lista de episodios.

## Video directo

La edición de TV reproduce MP4 y HLS dentro de Eri. AnimeX queda fuera del paquete porque solo entrega páginas. En las fuentes mixtas, cada opción debe devolver video directo para aparecer en **Servidores**. Durante un video pulsa **abajo dos veces** y elige **Servidores**. La comprobación se cancela cuando sales del menú o cambias de episodio. Las fuentes aún necesitan Internet para consultar sus catálogos y obtener los enlaces.

Eri TV prioriza la mayor resolución anunciada al iniciar el episodio. En HLS conserva la lista principal cuando las pistas de audio o subtítulos dependen de ella, cuando la variante usa otro origen o cuando la selección directa falla. En MP4 compara las variantes que la misma fuente identifica como versiones compatibles. Desde **Calidad** puedes elegir otra resolución cuando se ofrece. Si el video da tirones, bajar la resolución de ese episodio puede reducir la carga de la TV.

Si un episodio solo tiene páginas o el enlace dejó de funcionar, prueba **Reintentar** o vuelve a **Buscar** y elige otra fuente para ese título. Eri TV bloquea las páginas de reproducción, los enlaces al navegador y los reproductores externos. La aplicación de TV omite también el lector, la gestión de descargas y las funciones de comunidad.

## Compilación y actualizaciones

Para esta Insignia se usa ARM de 32 bits (`armeabi-v7a`). La variante `mobile` conserva la interfaz del teléfono. Entorno de compilación local con Flutter 3.50.1, JDK 17 y Android SDK 36.

```sh
flutter pub get
flutter test --flavor tv -j 1 test/tv_*_test.dart
flutter build apk --release --flavor tv --target-platform android-arm --split-per-abi --build-number=22
```

Para ejecutar también las pruebas del motor de las extensiones, configura `LIBQUICKJSC_TEST_PATH` con la ruta a `libquickjs_c_bridge_plugin.so` de la compilación de Linux.

Para firmar, utiliza el archivo local excluido de Git `android/key.properties` con las propiedades `storeFile`, `storePassword`, `keyAlias` y `keyPassword`, o las variables `KEYSTORE`, `KEYSTORE_PASSWORD`, `KEY_ALIAS` y `KEY_PASSWORD`. Conserva la clave fuera del repositorio. Para actualizar sin perder los datos, usa la misma firma y una versión igual o superior.

Con ADB ya autorizado en la TV, selecciona el dispositivo de la lista y usa su identificador en lugar de `SERIAL`.

```sh
adb devices -l
adb -s SERIAL install -r build/app/outputs/flutter-apk/app-armeabi-v7a-tv-release.apk
adb -s SERIAL shell am start -a android.intent.action.MAIN -c android.intent.category.LEANBACK_LAUNCHER -n com.skcontreras.eri.tv/com.jiruhub.app.MainActivity
```
