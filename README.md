<div align="center">
  <img src="assets/icon/sameeri.png" width="96" alt="">
  <h1>Sameeri · サメeri</h1>
  <p>Busca anime, manga y novelas en tus fuentes favoritas y retoma cada serie donde la dejaste.</p>
  <p><strong><a href="https://github.com/SkContreras/eri/releases/latest">Descargar para Windows y Linux</a></strong> · <a href="#instalación">Instalación</a> · <a href="docs/microsoft-store.md">Edición para Microsoft Store</a> · <a href="https://github.com/SkContreras/eri/issues">Reportar un problema</a></p>
</div>

## Elige tu edición

**[GitHub · versión estable 0.1.12](https://github.com/SkContreras/eri/releases/tag/v0.1.12)** conserva las extensiones, las descargas y el actualizador de escritorio. Los cambios del importador inteligente se prueban en el [ZIP de desarrollo para Windows](https://github.com/SkContreras/eri/actions/workflows/build-windows.yml) y se incluirán en la próxima versión. Las instrucciones de esta página corresponden a la edición de GitHub.

**[Microsoft Store · en preparación](docs/microsoft-store.md)** ofrece una biblioteca personal para Windows con reproducción local, favoritos y tres cortos con licencia abierta. Tiene su propio perfil. Puedes probar el ZIP portátil de [GitHub Actions](https://github.com/SkContreras/eri/actions?query=workflow%3A%22Sameeri+para+Microsoft+Store%22) antes de que llegue a la tienda.

![Descubrir con búsqueda en todas las fuentes, filtros y portadas de anime](docs/screenshots/descubrir.webp)

## De la búsqueda al siguiente episodio

1. En **Descubrir**, escribe un título y filtra por formato o fuente. Para añadir un sitio compatible, abre **Extensiones → Agregar fuente** y [pega su dirección](docs/url-source-imports.md).
2. Abre la ficha para elegir temporada, consultar episodios o guardar la serie en **Mi biblioteca**. Puedes ocultar las miniaturas que revelen detalles de la historia.
3. Vuelve a **Inicio → Continuar viendo** para retomar la reproducción. Si la fuente cambió y Sameeri no puede confirmar el episodio, te llevará a la ficha para elegirlo.

¿Solo tienes una imagen? Pégala con **Ctrl+V** en [Identificar anime](docs/anime-scene-identification.md) para buscar la serie y el episodio. Si tienes FFmpeg y ffprobe, también puedes importar un clip corto.

## Instalación

| Sistema | Descarga de la versión 0.1.12 | Cómo usarla |
| --- | --- | --- |
| Windows 10 y 11 · x64 | [Instalador EXE](https://github.com/SkContreras/eri/releases/download/v0.1.12/sameeri-0.1.12-windows-x64-autosetup.exe) · [SHA-256](https://github.com/SkContreras/eri/releases/download/v0.1.12/sameeri-0.1.12-windows-x64-autosetup.exe.sha256) | Ejecuta el instalador y abre Sameeri desde Inicio. |
| Windows · x64 | [Edición portátil ZIP](https://github.com/SkContreras/eri/releases/download/v0.1.12/sameeri-windows-x86_64.zip) · [SHA-256](https://github.com/SkContreras/eri/releases/download/v0.1.12/sameeri-windows-x86_64.zip.sha256) | Extrae la carpeta completa y abre `sameeri.exe`. |
| Linux · x86-64 | [Kit de instalación y actualización](https://github.com/SkContreras/eri/releases/download/v0.1.12/sameeri-linux-update-kit.tar.gz) | Incluye la aplicación, las extensiones y el lanzador. |

**Linux.** Cierra Sameeri y descarga el kit y su [archivo SHA-256](https://github.com/SkContreras/eri/releases/download/v0.1.12/sameeri-linux-update-kit.tar.gz.sha256) en la misma carpeta. Abre una terminal allí y ejecuta sin `sudo` lo siguiente.

```bash
sha256sum -c sameeri-linux-update-kit.tar.gz.sha256 &&
tar -xzf sameeri-linux-update-kit.tar.gz &&
bash sameeri-update/install-update.sh
```

Abre **サメeri** desde el menú de aplicaciones para usar tu perfil de Sameeri. Si actualizas, utiliza el mismo usuario y directorio de datos que en la instalación anterior.

## Fuentes y privacidad

Las extensiones determinan qué títulos y episodios están disponibles. Puedes usar el reproductor integrado, VLC o mpv. **Descargas** permite ver episodios sin conexión cuando la fuente lo autoriza. Para probarlo, elige **Animación libre** y descarga un corto de Caminandes.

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
