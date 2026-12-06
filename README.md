# サメeri

Versión personalizada de [JiruHub](https://github.com/jephersonRD/JiruHub) para Linux x86-64, con el título サメeri, icono propio y portada corregida de Nagatoro.

Cierra サメeri si está en ejecución y ejecuta estos comandos para instalarla en tu cuenta. Requiere Bash y xdg-user-dir; el instalador verifica sus dependencias antes de copiar archivos.

```bash
git clone https://github.com/SkContreras/eri.git
cd eri
./install.sh
```

Abre **サメeri** desde el menú de aplicaciones. El instalador incluye [JiruHub Latino](extensions/jiruhublatino.js) con la portada corregida. Para contenido de Terabox que requiera autenticación, usa tu propia sesión. También se instalan AnimeFenix, HentaiLA, JKAnime, MangaDex, TioAnime y TioHentai.

## Código fuente

Abre esta carpeta en VS Code. El proyecto usa Flutter 3.19.6. El punto de entrada es [lib/main.dart](lib/main.dart), el selector de fuentes está en [unified_catalog.dart](lib/views/pages/search/unified_catalog.dart) y la integración nativa de Linux en [linux/](linux/). Los recursos y traducciones están en [assets/](assets/).

Para compilar en Linux con Flutter 3.19.6 y las dependencias de desarrollo de GTK 3, Clang, CMake, Ninja y libmpv instaladas:

```bash
flutter pub get
flutter build linux --release
```

El ejecutable compilado queda en `build/linux/x64/release/bundle/`. El instalador usa el paquete precompilado de `app/` y selecciona las siete extensiones de esta edición del catálogo incluido en `extensions/`.

La base es JiruHub v0.1.3. Las personalizaciones de サメeri están incorporadas en el código. Se incluye el proyecto web en `Web/`, los archivos disponibles de las otras plataformas y los flujos de GitHub Actions originales, estos últimos como referencia en `upstream/.github/`.

## Sitio web (Vite/React)

El único proyecto web está en `Web/`. Desde la raíz del repositorio:

```bash
cd Web
npm ci
npm run dev
```

Para generar la versión de producción, ejecuta `npm run build` dentro de `Web/`. La salida queda en `Web/dist/`.

## Catálogo de extensiones e Isar

El repositorio conserva únicamente las siete extensiones instaladas por `install.sh`, más `extensions/anime_db.json`, recurso asociado a JiruHub Latino. El catálogo propio está en `index.json` y sus URL apuntan a esta versión. La configuración de repositorios externos de la aplicación no se modifica.

Isar se obtiene mediante las dependencias de `pubspec.yaml` (`isar`, `isar_flutter_libs` e `isar_generator`). No se requiere un submódulo para la compilación Linux habitual. Se retiran los scripts obsoletos de descarga masiva de extensiones y compilación manual de Isar para F-Droid; este último flujo no está configurado en esta edición.

## Instalación independiente y desinstalación

La aplicación se instala en `$XDG_DATA_HOME/sameeri` (por defecto `~/.local/share/sameeri`). El lanzador configura un perfil XDG separado en `$XDG_DATA_HOME/sameeri-profile`; no ejecutes directamente el binario precompilado si quieres conservar el aislamiento. El acceso directo es `sameeri.desktop`.

Para desinstalar conservando tus datos:

```bash
./uninstall.sh
```

Para eliminar también el perfil de サメeri, usa `./uninstall.sh --purge`. No se migra ni se elimina la instalación anterior de JiruHub. El aislamiento del paquete precompilado requiere una prueba de ejecución en Linux.
