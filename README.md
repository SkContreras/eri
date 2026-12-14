<div align="center">
  <img src="assets/icon/sameeri.png" width="96" alt="">
  <h1>Sameeri · サメeri</h1>
  <p>Busca anime, manga y novelas en tus fuentes favoritas y retoma cada serie donde la dejaste.</p>
  <p><strong><a href="https://github.com/SkContreras/eri/releases/latest">Descargar para Windows y Linux</a></strong> · <a href="https://eri-watch-party.vercel.app/">Explorar en la web</a> · <a href="#instalación">Instalación</a> · <a href="https://github.com/SkContreras/eri/issues">Reportar un problema</a></p>
</div>

![Descubrir con búsqueda en todas las fuentes, filtros y portadas de anime](docs/screenshots/descubrir.webp)

## De la búsqueda al siguiente episodio

1. En **Descubrir**, escribe un título y filtra por formato o fuente. Para añadir un sitio compatible, abre **Extensiones → Agregar fuente** y [pega su dirección](docs/url-source-imports.md).
2. Abre la ficha para elegir temporada, consultar episodios o guardar la serie en **Mi biblioteca**. Puedes ocultar las miniaturas que revelen detalles de la historia.
3. Vuelve a **Inicio → Continuar viendo** para retomar la reproducción. Si la fuente cambió y Sameeri no puede confirmar el episodio, te llevará a la ficha para elegirlo.

¿Solo tienes una imagen? Pégala con **Ctrl+V** en [Identificar anime](docs/anime-scene-identification.md) para buscar la serie y el episodio. Si tienes FFmpeg y ffprobe, también puedes importar un clip corto.

## Novedades de la versión 0.1.14

- Entra con Google desde la bienvenida o elige **Explorar sin cuenta**. En la barra de arriba, abre tu [perfil](docs/community.md), las notificaciones, los mensajes y las solicitudes de amistad.
- Elige avatar, portada, biografía y hasta ocho animes favoritos. Con **Copiar enlace** puedes compartir tu alias sin revelar el código privado de [sincronización de la biblioteca](docs/profiles.md).
- Pulsa **Unirse a sala** desde Inicio. [Watch Party](docs/watch-party.md) sigue la ficha y el episodio del anfitrión y espera a que el grupo esté listo. Usen la misma fuente compatible y actualicen todos a 0.1.14 o posterior.
- En el reproductor nativo, ajusta el encuadre, la iluminación, los controles y los subtítulos. Puedes activar Discord Rich Presence y revisar qué actividad has enviado.
- En la [web de Eri](https://eri-watch-party.vercel.app/) puedes buscar anime, guardar títulos en el navegador, consultar listas públicas de AniList y abrir invitaciones en la aplicación instalada.

![Bienvenida ilustrada de Eri](assets/community/welcome.webp)

## Instalación

| Sistema | Descarga de la versión 0.1.14 | Cómo usarla |
| --- | --- | --- |
| Windows 10 y 11 · x64 | [Instalador EXE](https://github.com/SkContreras/eri/releases/download/v0.1.14/sameeri-0.1.14-windows-x64-autosetup.exe) | Ejecuta el instalador y abre Sameeri desde Inicio. |
| Windows · x64 | [Edición portátil ZIP](https://github.com/SkContreras/eri/releases/download/v0.1.14/sameeri-windows-x86_64.zip) | Extrae la carpeta completa y abre `sameeri.exe`. El instalador registra los enlaces del navegador. |
| Linux · x86-64 | [Kit de instalación y actualización](https://github.com/SkContreras/eri/releases/download/v0.1.14/sameeri-linux-update-kit.tar.gz) | Incluye la aplicación, las extensiones y el lanzador. |

**Linux.** Cierra Sameeri y descarga el kit y su [archivo SHA-256](https://github.com/SkContreras/eri/releases/download/v0.1.14/sameeri-linux-update-kit.tar.gz.sha256) en la misma carpeta. Abre una terminal allí y ejecuta sin `sudo` lo siguiente.

```bash
sha256sum -c sameeri-linux-update-kit.tar.gz.sha256 &&
tar -xzf sameeri-linux-update-kit.tar.gz &&
bash sameeri-update/install-update.sh
```

Abre **サメeri** desde el menú de aplicaciones para usar tu perfil de Sameeri. Si actualizas, utiliza el mismo usuario y directorio de datos que en la instalación anterior.

## Fuentes y privacidad

[Política de privacidad](https://skcontreras.github.io/eri/privacidad/) · [Condiciones del servicio](https://skcontreras.github.io/eri/condiciones/)

Las extensiones determinan qué títulos y episodios están disponibles. Puedes usar el reproductor integrado, VLC o mpv. **Descargas** permite ver episodios sin conexión cuando la fuente lo autoriza.

En **Descubrir**, abre el engrane para decidir si quieres consultar AniList. Al activar esta opción, Sameeri envía títulos para completar fechas y géneros. Los permisos para recomendaciones, avances y música se gestionan por separado.

![Preferencias de Descubrir con la consulta de metadatos de AniList desactivada](docs/screenshots/preferencias.webp)

*Capturas de los componentes de escritorio de Sameeri con un catálogo de muestra. Las portadas y los resultados dependen de las fuentes activas.*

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

[Diagnóstico de vídeo en Linux](docs/media-kit-linux.md) · [Avances integrados](docs/webview-core.md) · [Proveedores de descargas](docs/episode-download-provider-contract.md)

</details>

## Comunidad y licencia

Para [informar de un error](https://github.com/SkContreras/eri/issues/new), incluye la versión de Sameeri, el sistema operativo y los pasos para reproducirlo. Oculta datos personales y credenciales en las capturas.

Sameeri deriva de [JiruHub](https://github.com/jephersonRD/JiruHub) y se distribuye bajo la [licencia GNU AGPL v3](LICENSE).
