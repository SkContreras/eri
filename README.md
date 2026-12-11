# サメeri

Versión personalizada de [JiruHub](https://github.com/jephersonRD/JiruHub) para Linux y Windows x86-64, con el título サメeri, icono propio y portada corregida de Nagatoro.

## Windows 10 y 11 (x64)

Descarga el instalador automático de [GitHub Releases](https://github.com/SkContreras/eri/releases) y haz doble clic. Instala Sameeri para tu usuario, añade el acceso directo a Inicio y abre la aplicación. Si falta WebView2, el instalador lo descarga de Microsoft y lo instala.

**Corrección de Windows en v0.1.6.** Si tienes la primera compilación de Windows, cierra Sameeri y vuelve a ejecutar el [instalador actualizado de v0.1.6](https://github.com/SkContreras/eri/releases/download/v0.1.6/sameeri-0.1.6-windows-x64-autosetup.exe). Conserva tu biblioteca, tu historial y tus ajustes. El modo **Automático** del reproductor integrado usa renderizado por software para evitar el parpadeo y los tirones observados en Windows. Si habías seleccionado **Hardware**, vuelve a **Automático** o **Software** en **Ajustes → Reproductor de vídeo → Renderizado de episodios** y abre el episodio de nuevo.

Los avances integrados de YouTube se habilitan en **Ajustes → Página de inicio → Reproducción de avances**. Selecciona el perfil **Equilibrado** o **Cinematográfico** para reproducirlos dentro de Sameeri.

Para usar la edición portátil, extrae todo el ZIP de Windows y abre `sameeri.exe` desde la carpeta extraída. Conserva `data/` y las DLL junto al ejecutable. Para actualizar, cierra la app y extrae el paquete nuevo en otra carpeta. El perfil y las extensiones se guardan en `%APPDATA%\SkContreras\Sameeri\jiruhub`. Las vistas web integradas requieren el [runtime de Microsoft Edge WebView2](https://developer.microsoft.com/microsoft-edge/webview2/).

Para compilar desde el código fuente, usa el SDK indicado en `.fvmrc` y Visual Studio 2022 con la carga **Desarrollo para el escritorio con C++**. Ejecuta desde PowerShell:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/build-windows.ps1
```

El script genera `build/windows/sameeri-windows-x86_64.zip` y su SHA-256. El flujo **Compilar Windows** de GitHub Actions también empaqueta y comprueba el arranque en Windows x64.

La edición instalada puede descargar y abrir el instalador de una versión nueva desde **Ajustes** cuando GitHub Releases publica el archivo `sameeri-<versión>-windows-x64-autosetup.exe` y su SHA-256. La edición portátil abre la página de la versión.

Windows y Linux permiten usar VLC o mpv como reproductor externo. Para usar mpv, instala el ejecutable y añádelo al `PATH`. Windows también ofrece PotPlayer.

## Linux (x86-64)

Cierra サメeri si está en ejecución. Para instalar el paquete histórico de `app/`, ejecuta estos comandos. Si quieres una compilación con YouTube integrado, sigue los pasos de la sección Código fuente. El instalador requiere Bash y xdg-user-dir.

```bash
git clone https://github.com/SkContreras/eri.git
cd eri
./install.sh
```

Abre **サメeri** desde el menú de aplicaciones. El instalador incluye [JiruHub Latino](extensions/jiruhublatino.js) con la portada corregida. Para contenido de Terabox que requiera autenticación, usa tu propia sesión. También se instalan AnimeAV1, AnimeFenix, AnimeX, HentaiLA, JKAnime, Katanime, MangaDex, TioAnime y TioHentai.

### Fluidez de los episodios en Linux

Al compilar esta versión, **Ajustes → Reproductor de vídeo → Aceleración de episodios → Automático** intenta usar la GPU tanto en línea como en Descargas. Si la imagen aparece en azul o negro, elige **Software** y vuelve a abrir el episodio. Se conservan las preferencias guardadas.

En X11 y XWayland, Flutter usa Skia y ejecuta la interfaz en un hilo separado de GTK. El cambio afecta a toda la ventana. Wayland nativo conserva la configuración de Flutter. Para comparar con el comportamiento anterior, cierra la aplicación y ejecuta el lanzador instalado con estas opciones temporales.

```bash
SAMEERI_X11_RENDERER=impeller SAMEERI_X11_UI_THREAD=shared \
  SAMEERI_EPISODE_RENDER_MODE=software \
  "${XDG_DATA_HOME:-$HOME/.local/share}/sameeri/launch-sameeri"
```

Al volver a abrir la aplicación desde el menú se usan los ajustes habituales. Consulta las [pruebas de cadencia](docs/pruebas/cadencia-60fps/eedbcf3-ui-separada/README.md) y las [opciones de diagnóstico](docs/media-kit-linux.md).

## Código fuente

Abre esta carpeta en VS Code. Las compilaciones de esta edición usan Flutter 3.50.1 y Dart 3.14.0. El punto de entrada es [lib/main.dart](lib/main.dart), el selector de fuentes está en [unified_catalog.dart](lib/views/pages/search/unified_catalog.dart) y la integración nativa de Linux en [linux/](linux/). Los recursos y traducciones están en [assets/](assets/).

Para compilar en Linux con Flutter 3.50.1 y las dependencias de desarrollo de GTK 3, Clang, CMake, Ninja, libmpv y WebKitGTK 4.1 instaladas:

```bash
bash scripts/build-release.sh
./install.sh build/linux/x64/release/bundle
```

El script compila con el identificador de escritorio `com.skcontreras.sameeri` para YouTube integrado. En `build/linux/x64/release/` deja el directorio `bundle/` y los archivos `sameeri-linux-x86_64.tar.gz` y `sameeri-linux-x86_64.tar.gz.sha256`, listos para adjuntar a una Release. Los avances requieren el permiso del usuario en Ajustes. Un paquete anterior conserva las opciones con las que se compiló.

El instalador usa el paquete que recibe y añade las mismas diez extensiones que instala Windows al iniciar por primera vez. Para comparar los cambios recientes en ambas plataformas, compila los dos paquetes desde el mismo commit. El paquete histórico de `app/` conserva las funciones de su compilación original.

En **Extensiones → Agregar fuente**, pega una dirección del sitio o un enlace directo MP4/HLS. ERI reconoce TioAnime, AnimeAV1, JKAnime y AnimeYT aunque pegues un enlace interno, y comprueba su catálogo antes de añadir o actualizar la extensión. Para otras webs intenta leer tarjetas, fichas, episodios y reproductores publicados en HTML o datos estructurados. Si no obtiene contenido o el sitio impide el acceso, muestra el motivo y permite reintentar; no crea una tarjeta vacía con el dominio. El reproductor integrado conserva la apertura en navegador cuando no hay un flujo compatible. Consulta [la importación de fuentes por URL](docs/url-source-imports.md) para conocer su alcance.

La base es JiruHub v0.1.3. Las personalizaciones de サメeri están incorporadas en el código. Se incluye el proyecto web en `Web/`, los archivos disponibles de las otras plataformas y los flujos de GitHub Actions originales, estos últimos como referencia en `upstream/.github/`.

La dependencia de avances de YouTube está fijada a `webview_core: 1.1.0`. Los scripts de distribución de Windows y Linux configuran el reproductor integrado. Consulta [los requisitos y las pruebas de WebView](docs/webview-core.md) antes de compilar.

## Inicio, biblioteca y episodios recientes

**Continuar viendo** ocupa la primera sección de Inicio. Muestra el último episodio de cada anime, ordenado por actividad reciente, con portada, porcentaje y tiempo restante. Las tarjetas reanudan el episodio guardado cuando su identidad sigue verificada; una fuente o lista incompatible abre la ficha para elegir el capítulo. El historial también recupera progreso ya guardado mediante las fichas locales, sin consultar otra web. Los intervalos del motor unificado conservan sus coordenadas y su edición.

**Mi biblioteca** se abre desde el corazón de la barra lateral; en Android también tiene un destino de navegación propio. Las recomendaciones usan una sola fila de iconos: pulgar abajo, ojo tachado, pulgar arriba y renovar. Los nombres permanecen como ayudas al pasar el cursor y etiquetas accesibles.

### Cómo aprende el recomendador

Guardar un anime sin verlo aporta una señal débil de 0.75. El pulgar arriba aporta 6 y el pulgar abajo −6; las notas bajas y el abandono conservan su señal negativa aunque el anime siga guardado. El perfil separa afinidades positivas y negativas, protege los géneros amplios frente a un rechazo aislado y combina la afinidad con recomendaciones comunitarias y calidad.

Renovar cambia representantes y páginas consultadas. El pool mezcla recomendaciones comunitarias, tendencias, populares y hasta tres búsquedas por géneros o etiquetas del perfil. Los candidatos y sus metadatos se guardan en la caché local; una instantánea pequeña permite mostrar Inicio al reabrir mientras se actualiza. El consentimiento de AniList describe las consultas de hasta veinte nombres para identificar el perfil, IDs conocidos y los rasgos derivados; las notas, el progreso y los contadores de interacción permanecen en el dispositivo.

En **Ajustes → Diagnóstico → Recomendaciones** puedes comprobar los títulos reconocidos, comparar configuraciones con Hit@10, recall@10 y nDCG@10, y consultar o borrar los contadores locales. La prueba reserva hasta tres animes bien valorados y usa el mismo catálogo actual para todas las variantes; no es una predicción temporal ni una medición de cuántos títulos nuevos puede encontrar. Consulta [el algoritmo, sus límites y su evaluación](docs/recommendations.md).

## Detalle por temporada y música

Inicio y Buscar conservan la identidad del anime al abrir su ficha. La temporada o entrega seleccionada actualiza el título, la portada y el fondo, y mantiene coherentes las miniaturas, la acción de continuar y la música. Las listas de episodios originales y unificadas comparten cabecera y tarjetas con número sobre la imagen, botón central, título, fuente/calidad, progreso y duración.

La pestaña **Música**, en escritorio y Android, obtiene openings y endings de **AnimeThemes** con un permiso propio desactivado inicialmente. El audio se inicia manualmente y se detiene antes de abrir un episodio o un tráiler. YouTube y Spotify son botones que abren el navegador. Consulta [el funcionamiento, la caché y los permisos](docs/anime-detail-music.md).

## Sitio web (Vite/React)

El único proyecto web está en `Web/`. Desde la raíz del repositorio:

```bash
cd Web
npm ci
npm run dev
```

Para generar la versión de producción, ejecuta `npm run build` dentro de `Web/`. La salida queda en `Web/dist/`.

## Catálogo de extensiones e Isar

El repositorio incluye las diez extensiones instaladas por `install.sh`, el adaptador de AnimeYT que usa **Agregar fuente** y `extensions/anime_db.json`, recurso asociado a JiruHub Latino. El catálogo propio está en `index.json`.

Isar se obtiene mediante las dependencias de `pubspec.yaml` (`isar`, `isar_flutter_libs` e `isar_generator`). No se requiere un submódulo para la compilación Linux habitual. Se retiran los scripts obsoletos de descarga masiva de extensiones y compilación manual de Isar para F-Droid; este último flujo no está configurado en esta edición.

## Instalación independiente y desinstalación

La aplicación se instala en `$XDG_DATA_HOME/sameeri` (por defecto `~/.local/share/sameeri`). El lanzador configura un perfil XDG separado en `$XDG_DATA_HOME/sameeri-profile`; no ejecutes directamente el binario precompilado si quieres conservar el aislamiento. El acceso directo es `sameeri.desktop`.

Para desinstalar conservando tus datos:

```bash
./uninstall.sh
```

Para eliminar también el perfil de サメeri, usa `./uninstall.sh --purge`. No se migra ni se elimina la instalación anterior de JiruHub. El aislamiento del paquete precompilado requiere una prueba de ejecución en Linux.

## Paso 0: Preparación para el rediseño de escritorio (pendiente local)

Usa Flutter 3.50.1 (consulta `.fvmrc`) y ejecuta desde la raíz:

```bash
flutter --version
flutter pub get
flutter run -d linux
```

Durante la iteración usa `r` para hot reload y `R` para hot restart. Reserva `flutter build linux --release` para empaquetar una versión final.

### Tipografía

1. Descarga [Plus Jakarta Sans](https://fonts.google.com/specimen/Plus+Jakarta+Sans) desde Google Fonts. Copia las variantes estáticas Regular, Bold y ExtraBold a `assets/fonts/` con los nombres indicados abajo. Conserva también su licencia OFL. Si la descarga incluye fuentes variables, usa las variantes estáticas o genera las instancias correspondientes.
2. Agrega la familia a la sección `flutter:` existente de `pubspec.yaml`, sin duplicar esa sección ni eliminar `assets:`.

```yaml
  fonts:
    - family: PlusJakartaSans
      fonts:
        - asset: assets/fonts/PlusJakartaSans-Regular.ttf
        - asset: assets/fonts/PlusJakartaSans-Bold.ttf
          weight: 700
        - asset: assets/fonts/PlusJakartaSans-ExtraBold.ttf
          weight: 800
```

3. En `lib/main.dart`, dentro de `_buildDesktopMain`, ajusta el `DefaultTextStyle`:

```dart
style: const TextStyle(
  fontFamily: "PlusJakartaSans",
  fontFamilyFallback: [
    "Noto Sans CJK JP",
    "Noto Sans CJK SC",
    "Noto Sans CJK KR",
    "Noto Sans CJK TC",
    "Noto Sans CJK HK",
    "Microsoft Yahei",
    "SimSun",
    "Arial Unicode MS",
  ],
),
```

En Arch Linux, instala las fuentes de respaldo si no existen: `sudo pacman -S noto-fonts-cjk`. Verifica que `サメeri` y textos japoneses se rendericen correctamente y que los controles de Fluent UI hereden la fuente; si no, configura también sus temas de escritorio. Mantén la tipografía móvil sin cambios. Después de incorporar los archivos ejecuta `flutter pub get` y reinicia completamente la aplicación.

No se han declarado los archivos TTF en el código todavía: hacerlo sin los recursos reales rompería la compilación. El ZIP de Noto existente en el repositorio no se ha verificado como fuente utilizable.

## Mantenimiento pendiente: limpieza del historial Git

La eliminación de `links.txt` y las extensiones sobrantes en un commit no borra los objetos históricos. Antes de publicar, audita también las extensiones conservadas, los catálogos y el binario precompilado, y elimina todo material no autorizado. Integra las correcciones revisadas antes de iniciar la limpieza; coordina con colaboradores y guarda un respaldo privado y temporal si es necesario.

En Arch Linux, instala `git-filter-repo` y crea un clon espejo nuevo:

```bash
sudo pacman -S git-filter-repo
git clone --mirror https://github.com/SkContreras/eri.git eri-clean.git
cd eri-clean.git
```

Genera una lista de rutas históricas a retirar, incluyendo `links.txt` y todas las extensiones descartadas en la versión final. Revisa la lista manualmente y añade otras rutas identificadas durante la auditoría. En Bash, desde el clon espejo (la rama main debe contener ya la limpieza):

```bash
git log --all --format= --name-only -- extensions/ | sort -u > /tmp/eri-historical-extensions.txt
git ls-tree -r --name-only refs/heads/main -- extensions/ | sort -u > /tmp/eri-current-extensions.txt
comm -23 /tmp/eri-historical-extensions.txt /tmp/eri-current-extensions.txt > ../eri-remove-paths.txt
printf '%s\n' links.txt >> ../eri-remove-paths.txt
cat ../eri-remove-paths.txt
git filter-repo --paths-from-file ../eri-remove-paths.txt --invert-paths
git log --all -- links.txt
```

Comprueba todas las rutas de la lista con `git log --all -- <ruta>`, revisa las ramas y etiquetas y prueba el código desde un clon de trabajo del historial limpio. Solo tras verificarlo, restablece el remoto si filter-repo lo retiró y coordina la sustitución de las ramas y etiquetas afectadas mediante force push; no uses `git push --mirror` indiscriminadamente. Los colaboradores deberán volver a clonar o realinear su trabajo sin reintroducir el historial antiguo. Las referencias de PR, cachés, forks y clones ajenos pueden conservar objetos; consulta la [documentación de GitHub](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/removing-sensitive-data-from-a-repository) sobre los límites y vías de retirada. La reescritura no sustituye una revisión de derechos de autor.

## Verificaciones locales antes de publicar

- `bash -n install.sh launch-sameeri.sh uninstall.sh`; comprobar instalación, lanzamiento y desinstalación en un perfil de prueba y confirmar que JiruHub original no cambia.
- `flutter analyze`, `flutter run -d linux` y `flutter build linux --release`; comprobar fuentes, perfil XDG y comportamiento del actualizador interno.
- En `Web/`, ejecutar `npm ci` y `npm run build`.
- Identificar el commit base exacto de JiruHub antes de reconstruir su relación histórica; no inventar commits originales.

## Paso 1: Modelo de paleta dinámica

Implementado en [`lib/theme/sameeri_palette.dart`](lib/theme/sameeri_palette.dart). Usa la dependencia `palette_generator` ya declarada para calcular fondo, superficie, acento, acento suave y acento alternativo a partir de una imagen. Incluye una paleta de respaldo y `onAccent` para seleccionar el color de texto.

Pendiente local: ejecutar `flutter analyze lib/theme/sameeri_palette.dart` y comprobar visualmente el contraste con distintas imágenes cuando se conecte el modelo a la interfaz. Este paso no modifica todavía los widgets ni la selección de imágenes.

## Paso 2: Controlador de paleta

Implementado en [`lib/controllers/palette_controller.dart`](lib/controllers/palette_controller.dart) y registrado permanentemente con GetX antes de `runApp(const MainApp())`. Mantiene una paleta reactiva, reutiliza resultados por clave y conserva el último color válido si falla la extracción.

Pendiente local: `flutter analyze lib/controllers/palette_controller.dart lib/main.dart`. Al conectar las imágenes a la interfaz, verificar cambios reactivos, aciertos de caché y errores de carga. El controlador todavía no cambia los colores de los widgets; la caché vive en memoria durante la sesión.

## Paso 3: Tema Fluent oscuro y transparente

El tema de escritorio en `lib/main.dart` fuerza `ThemeMode.dark` y establece `scaffoldBackgroundColor` y `micaBackgroundColor` transparentes. El tema móvil permanece sin cambios. El fondo neón se incorporará en un paso posterior.

Pendiente local: realizar una búsqueda completa de superficies opacas y validar los parámetros del tema con la versión instalada de Fluent UI:

```bash
 grep -rn 'ScaffoldPage\|Mica(' lib
 flutter analyze lib/main.dart
 flutter run -d linux
```

Revisar los resultados y también los fondos explícitos de los contenedores y NavigationView. Hacer transparentes únicamente las superficies estructurales que oculten el fondo, conservando la legibilidad de tarjetas, diálogos, reproductores y lectores. La revisión parcial de las páginas principales no encontró llamadas directas a ScaffoldPage o Mica; no equivale a una auditoría completa ni a una prueba visual.

## Paso 4: Fondo neón

Implementado en `lib/views/widgets/shell/neon_background.dart` e integrado en el constructor de escritorio de `lib/main.dart`. Incluye fondo base, tres resplandores radiales y dos franjas diagonales. Todas las capas interpolan sus colores en 800 ms; las capas decorativas ignoran eventos del puntero. El tema móvil no se modifica.

Pendiente local: ejecutar `flutter analyze lib/views/widgets/shell/neon_background.dart lib/main.dart` y `flutter run -d linux`. Comparar con el mockup y ajustar alineaciones, radios y opacidades en distintos tamaños de ventana; comprobar que las superficies Fluent no oculten el fondo y que los controles sigan siendo interactivos. Los valores iniciales corresponden a la propuesta, sin validación visual. La actualización desde imágenes todavía requiere conectar las llamadas a `PaletteController.updateFrom`.

## Paso 5: Cascarón de escritorio

Se reemplaza NavigationView en `lib/views/pages/main_page.dart` por una barra de título de 56 px y una sidebar flotante de 64 px, con blur de 18, botones reactivos y acento de la paleta. Las cinco rutas e índices originales, acciones de página, controles de ventana y persistencia de tamaño y posición se conservan. El fondo NeonBackground sigue en el builder de escritorio de main.dart para evitar dibujar dos fondos. Android queda sin cambios. El icono de menú es decorativo por ahora.

Pendiente local: `flutter analyze lib/views/pages/main_page.dart` y `flutter run -d linux`. Validar navegación de los cinco destinos, retroceso, acciones, tooltips, arrastre, minimizar/maximizar/cerrar, tamaños de ventana pequeños, contraste y cambios de paleta. Revisar posibles dependencias de NavigationView en los widgets hijos.

## Paso 6: Hero destacado

Se incorpora `lib/views/widgets/home/featured_hero.dart` y se sustituye el Hero de demostración de StreamingHome por datos reales de historial/favoritos. El fondo exterior es transparente, los backdrops se obtienen mediante TMDB y las imágenes verticales no se amplían como fondo. Sin backdrop se mantiene un degradado. La acción Ver abre la ruta de detalle; Mi lista usa DatabaseService.toggleFavorite y actualiza HomePageController. Las secciones inferiores reutilizan los widgets existentes con datos reales, en lugar de registros ficticios. No se inventa un porcentaje de afinidad ni un enlace de vídeo. El reproductor opcional queda preparado para una URL autorizada en el Paso 7.

Pendiente local: `flutter analyze lib/views/widgets/home/featured_hero.dart lib/views/widgets/home/streaming_home.dart` y `flutter run -d linux`. Comprobar una cuenta vacía, historial/favoritos, TMDB configurado y sin configurar, navegación, guardado y eliminación de favoritos, contraste y dimensiones. Android no usa StreamingHome.

## Pasos 7 y 8: Tráilers y recomendaciones

El Hero usa zoom reversible de 14 s y un botón de tráiler que abre YouTube en el navegador. AniList proporciona metadatos y el ID de YouTube; Jikan es respaldo cuando existe idMal. No se extraen streams de YouTube ni se usan episodios como avances. No se incluyen vídeos ni nuevas dependencias. La caché de metadatos usa Hive (24 h, respaldo anterior ante fallos); no modifica esquemas Isar.

La recomendación usa hasta ocho títulos distintos del historial/favoritos, coincidencia exacta normalizada con AniList, frecuencia de géneros y hasta 35 candidatos populares no adultos. Se excluyen títulos conocidos e identificadores observados, se exige un banner horizontal y se muestra un porcentaje heurístico solo con coincidencia positiva. Para recomendaciones nuevas, Ver abre la búsqueda existente con el título precargado; no se inventan URL de extensión ni se permite guardar un favorito sin identificador real. Los registros conocidos mantienen sus acciones de detalle y favoritos. Sin historial, coincidencias o red, se mantiene el Hero anterior o el estado vacío. No se implementa TMDB videos ni Kitsu en este paso; TMDB continúa siendo proveedor de backdrops para registros conocidos.

Pendiente local: ejecutar flutter analyze y flutter run -d linux; comprobar tráiler externo, caché y errores de red, títulos ambiguos, perfil vacío, exclusiones, navegación con consulta, porcentajes y zoom con reducción de movimiento. Validar que las políticas y términos de las APIs permitan el uso previsto y que el usuario autorice enviar títulos de su biblioteca para obtener metadatos.

## Paso 9: Continuar viendo

El escritorio usa `lib/views/widgets/home/continue_watching.dart` para mostrar hasta tres registros bangumi reales, ordenados por fecha, procedentes de HomePageController. VideoController guarda progress y totalProgress como segundos enteros en texto; el parser también acepta mm:ss y hh:mm:ss. Las tarjetas usan capturas locales o imágenes HTTP(S), con respaldo si faltan o fallan; muestran porcentaje y minutos restantes limitados al intervalo válido. Los colores reaccionan a la paleta y cada tarjeta abre /detail con package y url originales. En ventanas estrechas se apilan para evitar desbordamientos. El historial de manga/novelas mantiene el componente anterior; Android no cambia.

Pendiente local: `flutter analyze lib/views/widgets/home/continue_watching.dart lib/views/widgets/home/streaming_home.dart` y `flutter run -d linux`. Probar historial vacío, uno a tres registros, capturas inexistentes, tiempos inválidos o cero, progreso completo, navegación y actualización al regresar del reproductor. La fila nueva no reproduce directamente ni incluye el menú contextual del componente anterior.

## Paso 10: Mi biblioteca

El escritorio aplana los favoritos reales de HomePageController y los ordena por fecha. MyLibrary muestra pósters de 132 px, proporción .72, radio 14, separación 22 y reflejo vertical del 28% con máscara de opacidad. Cada tarjeta abre su detalle; Ver todo abre /favorites sin filtro de tipo, conservando las rutas por categoría. La cabecera compartida usa etiqueta con espaciado 2, título 26 w800 y chevron del acento. Continuar viendo usa la misma cabecera y abre el historial completo de vídeo en un diálogo. Android conserva su interfaz anterior. La fila de inicio muestra los favoritos ya cargados (hasta 20 por categoría); la página completa consulta todos.

Pendiente local: flutter analyze y flutter run -d linux. Validar reflejos, imágenes ausentes, scroll horizontal, favoritos de distintas categorías, navegación, diálogo de historial, cambio de paleta y tamaños de ventana. No se ha comprobado visualmente el resultado.

## Paso 11: Compilar, probar y publicar (pendiente local)

Trabaja desde la rama de corrección hasta que el PR se fusione. Completa primero las fuentes del Paso 0. En Linux x86-64, con Flutter 3.35.7 y sus dependencias nativas instaladas, ejecuta desde la raíz:

```bash
flutter --version
flutter doctor -v
flutter pub get
flutter analyze
flutter test
flutter run -d linux
```

Usa r para hot reload y R para hot restart. Comprueba el resultado antes de compilar release:

```bash
bash scripts/build-release.sh
bash -n install.sh launch-sameeri.sh uninstall.sh
./install.sh build/linux/x64/release/bundle
```

El instalador acepta directamente el bundle compilado (ejecutable jiruhub, lib/ y data/); si no trae icon.png, usa assets/icon/logo.png. No hace falta copiarlo encima del app/ histórico ni modificar archivos binarios rastreados. Cierra la aplicación anterior antes de instalar. Comprueba el perfil aislado y que la instalación original no se altere.

### Checklist visual y funcional

- [ ] El fondo cambia de color al cambiar el anime destacado y las transiciones son suaves; probar al menos dos backdrops distintos.
- [ ] El acento aparece en el botón principal, indicador de sidebar, barras de progreso y borde izquierdo del Hero; rosa con la paleta fallback.
- [ ] El acento alternativo aparece en la afinidad y el borde derecho; verde azulado con la paleta fallback. Los colores extraídos de imágenes pueden variar.
- [ ] La sidebar es un panel flotante redondeado con margen visible y desenfoque; no una barra pegada al borde.
- [ ] El Hero usa una imagen horizontal nítida, zoom suave y tráiler externo cuando existe; sin red o imagen no queda inutilizable.
- [ ] Continuar viendo muestra progreso real, capturas y navegación correctos.
- [ ] Mi biblioteca muestra reflejos, títulos, scroll horizontal y Ver todo funcional.
- [ ] Comprobar navegación, arrastre, controles de ventana, ventanas estrechas, caracteres japoneses, errores de consola y consumo de recursos.
- [ ] Comprobar perfil vacío, caché, privacidad de consultas externas y ausencia de regresiones en Android.

### Distribución mediante GitHub Releases

Tras validar el release y auditar derechos de distribución del bundle, extensiones y recursos, empaqueta el bundle completo (no solo jiruhub). Ejemplo desde la raíz, usando Bash:

```bash
mkdir -p dist
tar -czf dist/sameeri-linux-x86_64.tar.gz -C build/linux/x64/release bundle
(cd dist && sha256sum sameeri-linux-x86_64.tar.gz > sameeri-linux-x86_64.tar.gz.sha256)
```

Crea una Release en GitHub vinculada al commit probado y adjunta el tar.gz y su archivo SHA-256. No subas el bundle al historial Git. El directorio dist/ ya está ignorado. Para instalar desde un archivo descargado, verifica `sha256sum -c sameeri-linux-x86_64.tar.gz.sha256` desde la carpeta de descarga, extrae el archivo y ejecuta ./install.sh con la ruta absoluta del directorio bundle desde el checkout correspondiente de las fuentes. El instalador y los recursos auxiliares siguen en el repositorio.

El app/ precompilado histórico continúa rastreado hasta validar la nueva distribución; no actualizarlo mediante commits. Retirarlo posteriormente en un commit separado y, si corresponde, incluirlo en la auditoría de historial. No se ha generado ni publicado un release nuevo en este paso.

### Corrección de avisos en escritorio

Los errores al abrir un tráiler o actualizar favoritos utilizan `showPlatformSnackbar` del proyecto: Fluent InfoBar en escritorio y SnackBar en Android. Se evita depender de un ScaffoldMessenger sin Scaffold registrado, y se conserva el fondo transparente. Pendiente local: provocar ambos errores y verificar que el aviso sea visible y no genere excepciones.

### Corrección del actualizador

La consulta de actualizaciones utiliza exclusivamente `https://api.github.com/repos/SkContreras/eri/releases/latest`. Solo se anuncian versiones estables numéricamente superiores (etiquetas `vX.Y.Z` o `X.Y.Z`; el número de build no cuenta). Un 404 no inicia ninguna instalación y la comprobación manual informa que no hay Release. El botón abre la página de la Release oficial del fork; se retira el actualizador heredado que descargaba y sobrescribía el directorio del ejecutable. Instalar manualmente mediante el procedimiento del Paso 11, verificando checksum y perfil aislado. No se modifica el repositorio de extensiones. Pendiente local: probar versiones iguales, anteriores y superiores, ausencia de Release, desconexión y apertura del navegador. No se publicó ninguna Release.

### Corrección del monitor BT

MainController ya no registra callbacks persistentes por fotograma. BTServerUtils mantiene un único temporizador de diez segundos, realiza una comprobación inicial, evita solicitudes simultáneas y cancela el monitor al cerrar su controlador. La petición de versión local se cancela a los cuatro segundos. Si no existe el binario no se consulta HTTP. El arranque evita procesos duplicados y deja de pasar un argumento literal `&`. Los estados pueden tardar hasta un intervalo en reflejar cambios externos. Pendiente local: verificar inicio, parada, instalación/desinstalación de BT, cierre de controlador y consumo de CPU durante animaciones. No se alteran las fuentes de descarga de BT.

### Corrección de recomendaciones y privacidad

La búsqueda automática de metadatos y recomendaciones del inicio queda desactivada por defecto, incluso en perfiles existentes. Ajustes > Recomendaciones en línea permite autorizarla explícitamente; se envían hasta ocho títulos a AniList y, si es necesario, el ID de MyAnimeList a Jikan para el tráiler. No se envía el progreso de reproducción. Se realizan grupos de hasta tres consultas concurrentes, con caché existente y comprobación del permiso antes de iniciar cada grupo. Al desactivar se cancelan las consultas Dio, se elimina la caché de descubrimiento y se descartan los resultados del Hero. La consulta automática de títulos a TMDB desde el inicio se retira; se permite usar metadatos TMDB ya guardados cuando se habilita el descubrimiento. Las acciones explícitas de detalle, extensiones, imágenes remotas de favoritos y sincronización AniList son independientes de este permiso. Las solicitudes ya recibidas por terceros no pueden retirarse. Pendiente local: comprobar perfil nuevo y existente, activar/desactivar mientras hay búsquedas, red lenta, caché y navegación. No se ejecutaron pruebas.

### Corrección del arranque y accesibilidad

El logger se inicializa antes de directorios y almacenamiento, con salida a consola hasta que ambos estén disponibles. La escritura a archivo se habilita después y sus fallos no se propagan. El parser de StartupOptions valida argumentos multi_window, JSON, tamaños y posiciones finitas; usa 1280x720 si el tamaño es inválido y omite posiciones inválidas. Una ventana auxiliar con argumentos incorrectos muestra un mensaje en vez de invocar runApp con null. Se conserva la escala de texto del sistema en escritorio. No se elimina ni reinicia almacenamiento corrupto automáticamente. Las posiciones válidas pero fuera de pantallas actuales no se verifican contra monitores; las dimensiones fijas de algunos widgets requieren revisión con escalas altas. Pendiente local: flutter test test/startup_options_test.dart, arranque con configuración corrupta, ventana auxiliar y escalas 125/150/200%. No se ejecutaron pruebas.

### Corrección del parpadeo de la decoración GTK

El runner Linux establece el título y `gtk_window_set_decorated(window, FALSE)` antes de mostrar la ventana. Ya no crea una GtkHeaderBar que Dart deba ocultar después. Se conserva el mapeo GTK normal, mostrando la ventana después de preparar la vista y registrar los plugins; Dart mantiene TitleBarStyle.hidden y restaura la geometría. Esto aborda el parpadeo de la decoración, no garantiza eliminar un posible fotograma vacío del motor o un cambio inicial de tamaño. No se modifica el runner de Windows ni el plugin de ventanas auxiliares. Pendiente local: recompilar (hot reload no actualiza C++), abrir desde cero varias veces en Hyprland/Wayland y, si está disponible, X11; comprobar barra personalizada, arrastre, minimizar/maximizar/cerrar y restauración de tamaño. No se ejecutaron pruebas.

### Dependencias y compilaciones reproducibles

Se fija flutter_windows_webview al commit `096d24d88454819b9f8a94af14a130cb372fa5ae`, ya registrado como resolved-ref en pubspec.lock; no se cambia el código de terceros ni se actualizan versiones. Se sincroniza el campo ref del lockfile. Mantener .fvmrc y pubspec.lock versionados y usar Flutter 3.35.7. Desde un checkout limpio: `flutter pub get --enforce-lockfile`; revisar `git diff --exit-code -- pubspec.lock` y luego analizar y compilar. Si el comando falla, revisar la resolución con el SDK fijado y no regenerar el lockfile sin revisar el diff. El pin no garantiza disponibilidad futura del repositorio remoto ni reproducibilidad binaria total.

No se eliminan Hive/Isar ni GetX/GoRouter: Hive contiene ajustes y caché, Isar contiene favoritos, historial y otros registros estructurados; GetX mantiene controladores y reactividad y navegación Android, GoRouter mantiene rutas de escritorio. Eliminar cualquiera requiere migración probada. Se confirmaron usos de android_intent_plus en external_player.dart, auto_orientation en video_controller.dart y screen_brightness/volume_controller en video_player_mobile_controls.dart. Flutter resuelve el pubspec completo, pero registra plugins nativos según plataforma; no equivale a incluir todos los binarios móviles en Linux. La dependencia Git de Windows se conserva hasta verificar sus usos y la compatibilidad de todas las plataformas; la búsqueda de código remota no devolvió coincidencias fiables, por lo que no se presume que esté sin uso.

Para una futura variante exclusivamente Linux: inventariar imports y plugins, aislar implementaciones por plataforma (los imports condicionales por dart.library.io no distinguen Android, Windows y Linux), decidir si se mantienen los destinos móviles y Windows, migrar ajustes con respaldo si se unifica persistencia, y verificar pub get, analyze, test y builds por destino antes de eliminar dependencias. No se ha ejecutado ninguna prueba ni resuelto el lockfile con Flutter en esta revisión.

### Análisis estático estricto

Se mantiene flutter_lints y se habilitan strict-casts, strict-inference y strict-raw-types en analysis_options.yaml. Se excluyen únicamente los archivos Dart generados que terminan en .g.dart (Isar y serialización JSON); las fuentes de los modelos y las pruebas siguen sujetas al análisis. La exclusión evita diagnósticos directos sobre código generado, no garantiza que dicho código compile ni evita errores de tipos en sus consumidores.

Validación local con el SDK fijado:

```bash
flutter pub get --enforce-lockfile
flutter analyze
flutter test
```

Es previsible que el código heredado y las integraciones JSON/Hive presenten nuevos diagnósticos. Corregirlos de forma incremental con tipos genéricos explícitos, comprobaciones de tipos y nullabilidad, sin desactivar globalmente las reglas ni añadir conversiones inseguras para silenciar errores. No se modifican los modelos generados manualmente; si corresponde, regenerarlos con el generador fijado en el proyecto. No se ha ejecutado el analizador ni se conoce todavía el número de diagnósticos nuevos. Esta configuración no certifica una compilación limpia.

### Instalador e identidad Linux

El escape de Exec se separa en desktop_exec (argumento entre comillas, caracteres reservados y %) y desktop_string (escape general del archivo desktop). Los dos niveles de escape de barra invertida son necesarios según el formato Desktop Entry; no se elimina el segundo nivel. También se escapa Icon y se crea explícitamente applications antes de escribir el acceso directo (ya se creaba durante la preparación). El identificador GTK del nuevo build es com.skcontreras.sameeri, con acceso directo com.skcontreras.sameeri.desktop y StartupWMClass correspondiente. El instalador retira el acceso directo anterior sameeri.desktop; el desinstalador reconoce ambos. El bundle histórico puede conservar su identidad GTK anterior hasta recompilar; comprobar la asociación de iconos en Wayland y X11.

Se conserva deliberadamente el nombre del ejecutable jiruhub, el nombre del paquete Dart y las rutas internas jiruhub dentro del perfil aislado sameeri-profile: renombrarlos sin una migración verificada podría perder el acceso al historial, favoritos y extensiones o romper el instalador del bundle histórico. No se modifica la identidad Android ni Windows en este paso. La separación de datos respecto de JiruHub depende de ejecutar launch-sameeri, no de lanzar el binario directamente. Para una migración futura, respaldar el perfil con la aplicación cerrada, inventariar todas las rutas y referencias, migrar únicamente el perfil del fork y validar actualización y desinstalación. No tocar los datos del JiruHub original.

Pendiente local: bash -n install.sh launch-sameeri.sh uninstall.sh; instalar en un XDG_DATA_HOME temporal, incluyendo espacios y caracteres especiales; validar el desktop con desktop-file-validate si está disponible, lanzar y desinstalar conservando datos. Recompilar Linux para aplicar el ID GTK y comprobar la identidad de ventana. No se ejecutaron pruebas.

## Siguiente actualización: Hero, privacidad y diseño adaptable

Se separan los permisos de metadatos del destacado, recomendaciones personalizadas y reproducción automática de avances. Los permisos nuevos quedan desactivados por defecto; el permiso previo de recomendaciones se conserva. El inicio puede usar metadatos TMDB ya almacenados y portadas existentes sin consultar títulos a AniList. Las búsquedas de metadatos del destacado y recomendaciones tienen tokens de cancelación y cachés separados; apagar una opción no revoca la otra. Las imágenes remotas existentes siguen descargándose desde sus proveedores. El Hero intenta banner AniList, backdrop TMDB guardado, portada desenfocada y degradado, en ese orden; la paleta se actualiza con la imagen disponible. Los avances del Hero usan referencias de YouTube. La reproducción integrada depende del permiso de YouTube y de la compilación; el inicio automático se puede activar por separado. El enlace al navegador sigue disponible cuando se encuentra un avance. Se adaptan la altura del Hero, botones, tarjetas de progreso y biblioteca a la escala de texto; el contenido del Hero puede desplazarse. No se ha reproducido el desbordamiento exacto ni ejecutado pruebas. Validar ventanas estrechas, títulos largos, escalas 100/150/200%, portadas locales y remotas, errores de imagen, permisos independientes y tráiler externo. No se modifica Android ni main.

### Restauración del icono de Eris

El recurso `assets/icon/sameeri.png` conserva el icono personalizado original de `app/icon.png` (Eris de cabello rojo). El instalador Linux siempre usa este recurso, independientemente del icono incluido en el bundle. CMake también lo incorpora como icon.png en el nuevo bundle. El logo heredado `assets/icon/logo.png` se conserva para no modificar Android. Pendiente local: reinstalar el bundle y comprobar el icono del acceso directo y del compositor; si este conserva el icono anterior, recargar su caché. No se ejecutaron pruebas.

### Actualización automática Linux (experimental)

Instalar primero esta versión mediante el instalador explícito del bundle para incorporar update-sameeri y el bloqueo del launcher. Solo Linux x86-64, instalación sameeri reconocida, Python >= 3.12, flock y sha256sum. Publicar una Release estable superior con sameeri-linux-x86_64.tar.gz (raíz bundle/) y sameeri-linux-x86_64.tar.gz.sha256. El archivo no debe contener enlaces simbólicos: materializar bibliotecas enlazadas dentro del bundle antes de empaquetar y verificar portabilidad. El actualizador descarga desde el repositorio oficial y verifica SHA-256 (integridad, no firma independiente), extrae en un directorio temporal hermano, espera el cierre, bloquea nuevas ejecuciones y sustituye únicamente sameeri/. Conserva sameeri-profile y los scripts locales. Reinicia mediante launch-sameeri. Si el proceso termina en los primeros cinco segundos intenta restaurar el programa anterior; no es una prueba completa de salud ni restaura migraciones de base de datos. Se conserva la instalación anterior en .sameeri-update.*/previous y el registro update.log. No elimina datos ni actualiza extensiones. Si faltan assets o el entorno no es compatible, se mantiene descarga manual. Validar primero con perfil de prueba y respaldo independiente; probar checksum incorrecto, archivo corrupto, bloqueo, falta de espacio y reinicio fallido. No se ejecutaron pruebas ni se publicó Release.

### Migración de Flutter (en validación)

Objetivo de pruebas locales: Flutter 3.50.1 / Dart 3.14.0. Se actualizan fluent_ui, flutter_i18n, package_info_plus y device_info_plus; las APIs ButtonState/ButtonStates se migran a WidgetStateProperty/WidgetState y los tipos ThemeMode/VisualDensity se toman de Fluent UI para el tema de escritorio. La resolución de los paquetes fue probada por el usuario; la compilación con estas correcciones todavía no está confirmada. El pubspec.lock anterior y .fvmrc histórico deben regenerarse/actualizarse tras validar el SDK objetivo; durante esta migración ejecutar flutter pub get (sin --enforce-lockfile), revisar el diff y entregar el lockfile generado. No instalar hasta que flutter build linux --release termine correctamente. No se ejecutaron pruebas por el asistente.

### Identidad Linux y diagnóstico de arranque

El ejecutable compilado pasa a llamarse sameeri; el instalador, launcher y actualizador aceptan también el nombre histórico jiruhub. Se establece el nombre del proceso GTK antes de crear la ventana. Se conservan el identificador GTK, los nombres de paquetes Dart y las rutas internas del perfil para evitar migraciones de datos. Se mantiene la atribución al proyecto original. Se añade pantalla de carga y errores visibles, trazas de arranque a stderr, contexto de traducción dinámico y tema Material explícito para componentes mixtos de escritorio. La causa exacta de la ventana gris aún no está confirmada. La instalación manual ya no sobrescribe extensiones existentes. Validar con perfil respaldado y ejecutar launch-sameeri desde terminal; no se ejecutaron pruebas. El nuevo binario se genera en build/linux/x64/release/bundle/sameeri.

### Corrección de pantalla gris (localizaciones)

La traza aportada por el usuario confirma el fallo en MaterialLocalizations.of desde DesktopMainPage._titleBar. Se declara flutter_localizations como dependencia directa del SDK y se registran los delegados Material, Widgets y Cupertino en FluentApp.router. El botón de retroceso tiene además un texto alternativo si no existe localización Material. Validar arranque y navegación, diálogos y controles Material; no se modifican datos del perfil. Compilación y ejecución pendientes de validación local.

### Variedad de recomendaciones

Se consultan hasta tres géneros frecuentes (35 resultados por género), con respaldo al catálogo popular si no hay resultados. La similitud ponderada penaliza géneros ajenos y gustos omitidos; el porcentaje es una heurística, no una probabilidad. Se selecciona entre hasta 12 títulos cercanos al mejor resultado y se evita repetir el último si existe alternativa. El botón Otra recomendación permite rotar sin reiniciar. Se mantiene el consentimiento previo, caché de 24 horas y exclusión de títulos conocidos. La última recomendación se elimina al desactivar el permiso. Validar con varias bibliotecas y sin red. No se ejecutaron pruebas.


### Descargas de episodios (rama de desarrollo)

En **Descargas → Episodios con descarga disponible**, ERI permite instalar y abrir la fuente opcional **Animación libre** con los tres cortos de Caminandes (licencia Creative Commons). Pulsa el icono de descarga junto a un episodio y vuelve a Descargas para reproducirlo cuando se complete. Los créditos y licencias están en la ficha y en [el contrato de proveedores](docs/episode-download-provider-contract.md). Otras extensiones necesitan anunciar una oferta de descarga autorizada; no se cambia su comportamiento de reproducción.


### Identificar anime desde una imagen

En **Identificar anime** selecciona una captura o pégala con **Ctrl+V** en Linux/Windows. Pulsa **Identificar anime** y después la tarjeta del resultado: ERI busca el anime en tus extensiones y abre el episodio reconocido cuando puede verificarlo; en caso de ambigüedad abre la ficha para elegirlo. También puedes importar un clip corto local si FFmpeg y ffprobe están instalados. No se envía el vídeo completo ni se guardan las imágenes. Véase [identificación de escenas](docs/anime-scene-identification.md) para entradas, reproducción, límites y pruebas.
