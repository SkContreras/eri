<div align="center">
  <img src="assets/icon/sameeri.png" width="88" alt="">
  <h1>Eri · サメeri</h1>
  <p>Descubre anime, manga y novelas, organiza tu biblioteca y retoma cada episodio donde lo dejaste.</p>
  <p><strong><a href="https://eri-watch-party.vercel.app/instalar">Descargar Eri</a></strong> · <a href="#instalación">Cómo instalar</a> · <a href="https://eri-watch-party.vercel.app/">Explorar en la web</a> · <a href="CHANGELOG.md">Historial de cambios</a></p>
</div>

<picture>
  <source media="(max-width: 600px)" srcset="docs/screenshots/guia/compacta.png">
  <img src="docs/screenshots/guia/descubrir.png" alt="Descubrir en Eri con búsqueda, filtros y portadas de un catálogo de ejemplo">
</picture>

## Instalación

Elige tu sistema. Si solo quieres consultar el catálogo o guardar títulos, puedes empezar desde [la web de Eri](https://eri-watch-party.vercel.app/).

### Android 7 o posterior

1. [Descarga la APK para Android](https://eri-watch-party.vercel.app/instalar#android) en tu teléfono o tableta.
2. Abre el archivo y pulsa **Instalar**. Si Android pide permiso para instalar desde el navegador, puedes retirarlo al terminar.
3. Abre Eri y sigue el asistente. Si ya usas una versión de prueba, instala la actualización sin desinstalar la anterior para conservar tus datos.

[Guía de Android y descarga directa](docs/android-mobile.md)

### Windows 10 y 11 · x64

- **Instalador.** En la [última versión de GitHub](https://github.com/SkContreras/eri/releases/latest), descarga el archivo que termina en `-windows-x64-autosetup.exe`. Ejecútalo y abre **Sameeri** desde Inicio.
- **Versión portátil.** [Descarga el ZIP](https://github.com/SkContreras/eri/releases/latest/download/sameeri-windows-x86_64.zip), extrae la carpeta completa y abre `sameeri.exe`.
- **[Microsoft Store](https://apps.microsoft.com/detail/9nsmfghqb282).** Pulsa **Instalar**. [Esta edición](docs/microsoft-store.md) tiene un perfil independiente y comienza sin fuentes de reproducción preinstaladas.

### Linux · x86-64

Descarga el [kit de instalación](https://github.com/SkContreras/eri/releases/latest/download/sameeri-linux-update-kit.tar.gz) y su [archivo SHA-256](https://github.com/SkContreras/eri/releases/latest/download/sameeri-linux-update-kit.tar.gz.sha256) en la misma carpeta. Cierra Eri, abre una terminal en esa carpeta y ejecuta estos comandos sin `sudo`.

```bash
sha256sum -c sameeri-linux-update-kit.tar.gz.sha256 &&
tar -xzf sameeri-linux-update-kit.tar.gz &&
bash sameeri-update/install-update.sh
```

Abre **サメeri** desde el menú de aplicaciones para usar tu perfil de Sameeri. Si actualizas, utiliza el mismo usuario y directorio de datos que en la instalación anterior.

## De la primera búsqueda al primer episodio

**El catálogo te ayuda a encontrar una serie. Para reproducirla necesitas una fuente compatible que ofrezca el episodio.**

1. **Elige una fuente.** En el asistente, pulsa **Ver fuentes**, selecciona una de confianza y elige **Instalar**. También puedes abrir el [catálogo de extensiones](https://eri-watch-party.vercel.app/extensiones) y pulsar **Instalar en Eri**.
2. **Busca la serie.** En **Descubrir**, escribe el título. Usa **Filtros** para acotar los resultados o **Por fuente** para comparar los catálogos.
3. **Abre la ficha.** Elige temporada y episodio. Guarda la serie en **Mi biblioteca** si quieres verla después.
4. **Retoma la reproducción.** Vuelve a **Inicio → Continuar viendo**. Si la fuente lo permite, también puedes [descargar episodios](docs/episode-downloads.md) para verlos sin conexión.

¿Tienes un enlace propio? En **Extensiones → Agregar fuente** puedes pegar la URL de un catálogo público, un vídeo MP4 o una lista HLS. Consulta [cómo añadir extensiones](docs/extensiones.md) para importar un archivo JavaScript.

## Más formas de usar Eri

- **Identifica una escena.** En escritorio, pega una captura con **Ctrl+V** en [Identificar anime](docs/anime-scene-identification.md) para buscar la serie y el episodio.
- **Lleva tu biblioteca contigo.** Inicia sesión con Google o Discord en la app y en [Mis listas](https://eri-watch-party.vercel.app/listas) para sincronizar favoritos, historial y progreso. Las descargas se quedan en el dispositivo.
- **Mira en grupo.** [Crea una sala](docs/watch-party.md) y comparte la invitación. Cada participante necesita acceso al episodio. También puedes [vincular tu servidor de Discord](docs/discord.md).
- **Personaliza la pantalla.** Cambia los colores y el número de columnas en **Ajustes → Apariencia**. En Android encontrarás **Ajustes** dentro de **Más**.

### Comunidad y noticias

Sigue a tus amigos, comenta publicaciones y guarda noticias para leerlas después. En **Gestionar fuentes** puedes elegir qué medios aparecen en tu muro.

![Muro de Comunidad con publicaciones, filtros y fuentes de noticias de ejemplo](docs/screenshots/guia/comunidad.png)

*Las capturas muestran la interfaz de Eri con datos de ejemplo. Los títulos disponibles dependen de tus fuentes.*

## Ayuda y privacidad

[Informar de un problema](https://github.com/SkContreras/eri/issues/new) · [Historial de cambios](CHANGELOG.md) · [Privacidad](https://skcontreras.github.io/eri/privacidad/) · [Condiciones del servicio](https://skcontreras.github.io/eri/condiciones/)

Al informar de un fallo, incluye la versión de Eri, tu sistema operativo y los pasos para reproducirlo. Oculta los datos personales de tus capturas.

<details>
<summary>Cómo diagnosticar una fuente en escritorio</summary>

1. En **Ajustes → Avanzado → Diagnóstico**, activa **Ventana de depuración**.
2. Selecciona la extensión y reproduce el fallo. En **Network**, pulsa **Copiar informe anónimo**.
3. Revisa el texto y adjúntalo a tu informe junto con el nombre de la fuente y la versión de Sameeri. La copia contiene estados HTTP, métodos y tiempos. Excluye direcciones, cabeceras, mensajes de error, cookies y contenido de las respuestas.

</details>

<details>
<summary><strong>Compilar desde el código fuente</strong></summary>

Usa la versión de Flutter indicada en [.fvmrc](.fvmrc). Desde la raíz del proyecto, ejecuta los comandos de tu plataforma.

**Linux** requiere Clang, CMake, Ninja y las bibliotecas de desarrollo de GTK 3, libmpv y WebKitGTK 4.1.

```bash
bash scripts/build-release.sh
bash install.sh build/linux/x64/release/bundle
```

**Windows** requiere Visual Studio 2022 con la carga de trabajo de desarrollo de escritorio con C++.

```powershell
powershell -NoProfile -File scripts/build-windows.ps1
```

[Diagnóstico de vídeo en Linux](docs/media-kit-linux.md) · [Uso de CPU y vídeo en Windows](docs/pruebas/cpu-windows/README.md) · [Avances integrados](docs/webview-core.md) · [Proveedores de descargas](docs/episode-download-provider-contract.md)

</details>

Sameeri deriva de [JiruHub](https://github.com/jephersonRD/JiruHub) y se distribuye bajo la [licencia GNU AGPL v3](LICENSE).
