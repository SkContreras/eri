# Publicar Sameeri para Linux y Windows

**0.1.18 está en revisión.** Los envíos a main solo dejan los artefactos de prueba en Actions. Esta versión figura en `MANUAL_ONLY` del [script de publicación](../scripts/publish-desktop-release.py). El trabajo con permiso de escritura queda desactivado para sus envíos automáticos. Una vez aprobada, la publicación requiere ejecutar el flujo de escritorio en main con `publish_release` activado. Una ejecución manual sin esa opción solo compila.

La validación de [Microsoft Store](microsoft-store.md) utiliza el mismo ZIP del instalador de Windows. Comprueba el MSIX con una identidad temporal y lo elimina. La identidad del publicador permanece en su equipo.

- Para una versión nueva, incrementar la versión estable **X.Y.Z+BUILD** en `pubspec.yaml`. Incrementar también BUILD. Fusionar en main. No crear la etiqueta ni publicar una Release a mano.
- El workflow de escritorio compila las dos plataformas desde el mismo commit, realiza las pruebas de arranque, instalación, conservación del perfil y actualización, y verifica el incremento de versión.
- La publicación comienza en borrador; los cuatro paquetes y sus cuatro SHA-256 se validan contra los metadatos del commit y se descargan de nuevo desde GitHub para comprobar su contenido. Solo entonces se marca como Latest.
- Si falla, no se publica el borrador. Reintentar manualmente el workflow de escritorio en main con `publish_release` activado. El borrador solo se reutiliza si corresponde al mismo commit; ante un borrador de otro commit, revisar manualmente y descartar únicamente el borrador incorrecto. Nunca mover etiquetas públicas ni sobrescribir archivos de una Release publicada.
- Un push de cambios sin incremento de X.Y.Z ejecuta las compilaciones sin publicar. La ejecución manual normal tampoco publica.
- v0.1.11 se creó sin archivos y conservaba la versión interna 0.1.10+9. v0.1.12+10 sustituye esa publicación incompleta sin reescribir etiquetas. El actualizador existente puede instalar directamente la última versión verificada.

## Recuperación de la publicación 0.1.12

El primer intento creó el borrador pero falló al buscarlo por etiqueta antes de que el listado lo mostrara. El script ahora usa el ID devuelto por POST y sube los archivos directamente al endpoint del borrador, sin depender de etiquetas públicas. El workflow de recuperación solo puede publicar el borrador 479971922 con los artefactos originales del run 49046971724; se verifica su commit, versión, pruebas exitosas, integridad y ascendencia en main. No se vuelve a compilar para esta recuperación. Si los archivos ya existen, se comprueban y nunca se sobrescriben.
