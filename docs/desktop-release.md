# Publicar Sameeri para Linux y Windows

**0.1.18 está en revisión.** Los envíos a main solo dejan los artefactos de prueba en Actions. Esta versión figura en `MANUAL_ONLY` del [script de publicación](../scripts/publish-desktop-release.py). El trabajo con permiso de escritura queda desactivado para sus envíos automáticos. Una vez aprobada, la publicación requiere ejecutar el flujo de escritorio en main con `publish_release` activado. Una ejecución manual sin esa opción solo compila.

La validación de [Microsoft Store](microsoft-store.md) compila su propio ZIP de Windows sin extensiones preinstaladas. Comprueba el MSIX con una identidad temporal y lo elimina. La identidad del publicador permanece en su equipo.

- Para una versión nueva, incrementar la versión estable **X.Y.Z+BUILD** en `pubspec.yaml`. Incrementar también BUILD. Fusionar en main. No crear la etiqueta ni publicar una Release a mano.
- El workflow de escritorio compila las dos plataformas desde el mismo commit, realiza las pruebas de arranque, instalación, conservación del perfil y actualización, y verifica el incremento de versión.
- La publicación comienza en borrador; los cuatro paquetes y sus cuatro SHA-256 se validan contra los metadatos del commit y se descargan de nuevo desde GitHub para comprobar su contenido. Solo entonces se marca como Latest.
- Si falla, no se publica el borrador. Reintentar manualmente el workflow de escritorio en main con `publish_release` activado. El borrador solo se reutiliza si corresponde al mismo commit; ante un borrador de otro commit, revisar manualmente y descartar únicamente el borrador incorrecto. Nunca mover etiquetas públicas ni sobrescribir archivos de una Release publicada.
- Un push de cambios sin incremento de X.Y.Z ejecuta las compilaciones sin publicar. La ejecución manual normal tampoco publica.
- v0.1.11 se creó sin archivos y conservaba la versión interna 0.1.10+9. v0.1.12+10 sustituye esa publicación incompleta sin reescribir etiquetas. El actualizador existente puede instalar directamente la última versión verificada.

## Caché de las compilaciones de escritorio

Las compilaciones de Windows y Linux comparten la [acción de preparación de Flutter](../.github/actions/flutter-desktop/action.yml). Cada sistema y arquitectura tiene su propia caché de herramientas de Flutter, Dart y paquetes de Pub. La clave incluye la revisión exacta de Flutter que se obtiene de `.fvmrc` y el hash de `pubspec.lock`.

El resumen de cada trabajo indica si la caché estaba vacía o si hubo una coincidencia exacta o parcial. Si cambia el archivo de bloqueo, se pueden recuperar las descargas de la misma revisión de Flutter. Los scripts siempre ejecutan `flutter pub get --enforce-lockfile` y generan los binarios e instaladores desde cero. Si hace falta invalidar todas las entradas, aumenta la versión del prefijo `eri-desktop-v1-` en `key` y `restore-keys`.

Para comprobar la reutilización sin publicar, ejecuta dos veces el flujo **Compilar y verificar Sameeri para escritorio** sobre el mismo commit, con `publish_release` desactivado. Espera a que termine la primera ejecución para que se guarde la caché. En la segunda, comprueba la coincidencia exacta en ambas plataformas.

Para medir el ahorro, suma los tiempos de preparación de Flutter, compilación del paquete y guardado de caché al final de cada trabajo. Compara el resultado con una ejecución del mismo código sin la acción de caché. La primera ejecución con la caché vacía incluye el coste inicial de guardarla. Las dos plataformas se ejecutan en paralelo.

## Recuperación de la publicación 0.1.12

El primer intento creó el borrador pero falló al buscarlo por etiqueta antes de que el listado lo mostrara. El script ahora usa el ID devuelto por POST y sube los archivos directamente al endpoint del borrador, sin depender de etiquetas públicas. El workflow de recuperación solo puede publicar el borrador 479971922 con los artefactos originales del run 49046971724; se verifica su commit, versión, pruebas exitosas, integridad y ascendencia en main. No se vuelve a compilar para esta recuperación. Si los archivos ya existen, se comprueban y nunca se sobrescriben.
