# Publicar Sameeri para Linux y Windows

- Para una versión nueva, incrementar la versión estable **X.Y.Z+BUILD** en `pubspec.yaml`. Incrementar también BUILD. Fusionar en main. No crear la etiqueta ni publicar una Release a mano.
- El workflow de escritorio compila las dos plataformas desde el mismo commit, realiza las pruebas de arranque, instalación, conservación del perfil y actualización, y verifica el incremento de versión.
- La publicación comienza en borrador; los cuatro paquetes y sus cuatro SHA-256 se validan contra los metadatos del commit y se descargan de nuevo desde GitHub para comprobar su contenido. Solo entonces se marca como Latest.
- Si falla, no se publica el borrador. Reintentar manualmente el workflow de escritorio en main con `publish_release` activado. El borrador solo se reutiliza si corresponde al mismo commit; ante un borrador de otro commit, revisar manualmente y descartar únicamente el borrador incorrecto. Nunca mover etiquetas públicas ni sobrescribir archivos de una Release publicada.
- Un push de cambios sin incremento de X.Y.Z ejecuta las compilaciones sin publicar. La ejecución manual normal tampoco publica.
- v0.1.11 se creó sin archivos y conservaba la versión interna 0.1.10+9. v0.1.12+10 sustituye esa publicación incompleta sin reescribir etiquetas. El actualizador existente puede instalar directamente la última versión verificada.
