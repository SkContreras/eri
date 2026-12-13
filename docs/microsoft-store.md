# Sameeri para Microsoft Store

**Estado actual.** Esta edición está en pruebas. Un paquete de vista previa permite revisar el producto y el proceso de compilación. La disponibilidad en la tienda depende de la reserva del nombre, la revisión del publicador y la certificación de Microsoft.

![Inicio de Sameeri para Windows con la muestra Atardecer y las opciones para agregar vídeos y fuentes](screenshots/store-inicio.png)

## Descargar y probar en Windows

1. Inicia sesión en GitHub. En [Actions → Sameeri para Microsoft Store](https://github.com/SkContreras/eri/actions?query=workflow%3A%22Sameeri+para+Microsoft+Store%22) abre una ejecución correcta y comprueba la rama y el commit.
2. Descarga `sameeri-store-portable-windows-x64`. Extrae el contenedor de GitHub Actions y después el ZIP que contiene. Conserva los archivos juntos y abre `sameeri_store.exe`.
3. Pulsa **Ver muestra** para reproducir [Atardecer](../store/atardecer.mp4), una animación original de 19 segundos que funciona sin conexión. Con **Agregar vídeos** (Ctrl+O) selecciona uno o varios archivos propios. Busca con Ctrl+F, marca el corazón, reproduce unos segundos, vuelve a Inicio y comprueba **Continuar viendo**.
4. Abre **Agregar fuente** (Ctrl+L). Selecciona un corto o pega [una ficha de ejemplo](https://commons.wikimedia.org/wiki/File:Caminandes-_Llama_Drama_-_Short_Movie.ogv). Revisa la licencia y el tamaño. Solo **Descargar y agregar** inicia la conexión. Escape permite cancelar.
5. Desconecta la red y abre el corto desde **Mi biblioteca**. En **Más opciones → Vaciar biblioteca** puedes eliminar las entradas y las copias descargadas. Tus archivos originales permanecen en disco.

Los artefactos de Actions caducan. Para regenerarlos usa **Run workflow** cuando el flujo esté en la rama predeterminada. Los binarios estables de GitHub siguen disponibles en [v0.1.12](https://github.com/SkContreras/eri/releases/tag/v0.1.12).

| Característica | GitHub | Microsoft Store |
| --- | --- | --- |
| Distribución | Instalador y paquetes portátiles de escritorio | MSIX para Windows x64 desde la compilación 19041 |
| Fuentes | [Importador por URL](url-source-imports.md), plantillas JS y extensiones editables | Vídeos elegidos por el usuario y tres cortos con licencia abierta |
| Reproducción | Reproductores y servicios de la edición comunitaria | Reproductor local integrado, progreso y favoritos |
| Actualización | Publicaciones del repositorio | Versiones distribuidas por Microsoft Store tras su certificación |
| Datos | Perfil comunitario existente | Perfil separado de Windows, con biblioteca protegida mediante DPAPI |

## Qué ocurre con cada actualización de Git

El [flujo de Store](../.github/workflows/microsoft-store.yml) se ejecuta al subir cambios a `main`, en la rama de prueba `codex/edicion-microsoft-store` y bajo demanda. La generación en `main` comienza cuando el responsable del repositorio integra los cambios. El flujo tiene acceso de lectura al código. Añade artefactos a la ejecución y deja la decisión de enviar a la tienda en manos del publicador.

| Artefacto | Contenido y uso |
| --- | --- |
| `sameeri-store-portable-windows-x64` | ZIP para probar la app sin instalarla y su SHA-256 |
| `sameeri-msix-x64` | MSIX sin firma local, SHA-256, manifiesto y `audit.json` con la identidad, la versión, el commit y las huellas de los archivos |
| `sameeri-store-capturas-es-en` | Inicio, biblioteca y fuente en español e inglés con datos de ejemplo, más el icono de 300 × 300 |

El código comunitario conserva `0.1.12+10`. Su [proceso de publicaciones](desktop-release.md) sigue siendo independiente. Para publicar una actualización comunitaria elige una **nueva** versión estable. La etiqueta y los instaladores de 0.1.12 se conservan.

La versión MSIX es `1.M.B.0`. El número de ejecución del flujo dividido entre 65536 da `M` y el residuo da `B`. Las ejecuciones 1 y 2 generan `1.0.1.0` y `1.0.2.0`. Un reintento repite la versión. Para publicar una actualización crea una ejecución nueva y verifica que supera la versión de Partner Center, sobre todo si se recreó el flujo. El cuarto campo se reserva para Microsoft. Consulta los [requisitos de versión MSIX](https://learn.microsoft.com/en-us/windows/apps/publish/publish-your-app/app-package-requirements?pivots=store-installer-msix).

## Configurar la identidad una vez

Reserva el nombre de la aplicación en [Partner Center](https://partner.microsoft.com/dashboard). Copia los valores exactos de **Identidad del producto** y del nombre reservado en **Settings → Secrets and variables → Actions → Variables** de este repositorio. Son datos que formarán parte del manifiesto público. No introduzcas contraseñas, certificados ni credenciales de la cuenta.

| Variable del repositorio | Valor |
| --- | --- |
| `STORE_IDENTITY_NAME` | `Package/Identity/Name` |
| `STORE_PUBLISHER` | `Package/Identity/Publisher` completo, incluido `CN=` |
| `STORE_PUBLISHER_DISPLAY_NAME` | `Package/Properties/PublisherDisplayName` |
| `STORE_DISPLAY_NAME` | Nombre para mostrar reservado para esta aplicación |

En Actions solo la rama `main` utiliza esos valores. Sin los cuatro valores configurados, una rama de prueba produce `Sameeri.Preview`. En `main`, cuatro valores vacíos producen la vista previa y una configuración parcial detiene la compilación.

- **`sameeri-preview-…msix`** identifica una prueba. Evita enviarlo a Partner Center.
- **`sameeri-partner-center-…msix`** utiliza la identidad configurada. Comprueba en el manifiesto que los cuatro campos coinciden con tu reserva. El script valida el formato localmente y carece de acceso a tu cuenta.

El MSIX de envío lo firma Microsoft al distribuirlo. Para instalar una copia privada en una máquina de pruebas sigue las [instrucciones de firma de MSIX](https://learn.microsoft.com/en-us/windows/msix/package/signing-package-overview). Conserva el artefacto original para el envío. Para probar solo la app, usa el ZIP.

## Cómo se separan las ediciones

[prepare.py](../store/prepare.py) genera un proyecto Flutter de Windows en `build/microsoft-store`. Selecciona las pantallas de `lib/store` y componentes compartidos de Sameeri, entre ellos la identidad tipográfica, el tema, el modelo de progreso y el cierre del reproductor. Usa el SDK de [`.fvmrc`](../.fvmrc), un ejecutable propio y un [archivo de dependencias bloqueadas](../store/pubspec.lock). Los recursos de navegador de media_kit y wakelock_plus se omiten en copias de compilación. Se conserva la caché de Pub.

El paquete excluye los JS de extensiones, QuickJS, los índices de fuentes, el editor, el navegador integrado y el actualizador de GitHub. [package.py](../store/package.py) rechaza archivos fuera de la lista permitida y comprueba la integridad del ZIP y del MSIX después de empaquetarlos. Un cambio de Flutter o de plugins que introduzca archivos desconocidos requiere revisar su función y licencia antes de ampliar la lista.

El reproductor solo recibe archivos locales. La adaptación en [media_kit](../third_party/media_kit/lib/src/player/native/player/real.dart) abre el archivo directamente cuando el único protocolo permitido es `file`. Así pueden mantenerse desactivadas las listas de reproducción y las referencias a archivos externos. El perfil comunitario conserva su configuración.

El [reproductor nativo para Windows](../store/native_player.cmake) utiliza [libmpv 0.42.0 con FFmpeg 9.1](https://github.com/media-kit/libmpv-win32-video-cmake/releases/tag/20261123) para x64. CMake verifica las huellas SHA-256 del archivo descargado y de la DLL. El empaquetador comprueba también las opciones que desactivan los intérpretes de JavaScript y Lua.

Para mostrar la imagen se usa [Direct3D 11](../third_party/media_kit_video_windows/README.md) con un renderizador de media-kit procedente de una propuesta pendiente de integración. Su código está fijado en el repositorio. Si Direct3D no está disponible, la aplicación usa un búfer de píxeles de hasta 1920 × 1080. Antes de la publicación comprueba en el hardware de destino el vídeo, el audio, los subtítulos integrados y la pantalla completa.

En **Licencias** se incluyen la AGPL, la GPL, las LGPL y [referencias al código fuente](../store/SOURCES.txt). Actions inserta el commit compilado en este último archivo. Conserva junto al paquete el código correspondiente de sus componentes nativos y las [instrucciones de compilación y parches](https://github.com/media-kit/libmpv-win32-video-cmake/tree/db25acb742186a801daa136a22dc99284f473464). El [registro de compilación de x64](https://github.com/media-kit/libmpv-win32-video-cmake/releases/download/20261123/build-x86_64.json) identifica cada revisión y archivo. Verifica por separado las condiciones de los binarios y del plugin de Flutter antes de distribuirlos.

El [diseño del icono y los paisajes](../lib/store/artwork.dart) se dibuja con Flutter. La [muestra de vídeo y su música](../tools/store-sample/valley.cpp) se generan a partir de código del proyecto bajo la [misma licencia](../LICENSE). Para reproducir el proceso en Linux x64 instala g++, pkg-config, los encabezados de Cairo y FFmpeg con libx264 y ejecuta `bash tools/store-sample/render.sh`. El archivo generado está en el repositorio para que las compilaciones de Windows puedan usarlo sin instalar estas herramientas.

El [catálogo compilado](../lib/data/services/open_animation.dart) acepta identificadores de obras concretas. Las direcciones pegadas se comparan localmente. Para descargar, la app construye una URL HTTPS fija por obra. Rechaza redirecciones, respuestas incompletas y cambios de SHA-256. Los originales se guardan sin modificar. Las páginas de Wikimedia documentan la autoría y las licencias.

| Obra | Autoría indicada en la ficha | Licencia |
| --- | --- | --- |
| [Llama Drama](https://commons.wikimedia.org/wiki/File:Caminandes-_Llama_Drama_-_Short_Movie.ogv) | Pablo Vazquez, Beorn Leonard, Francesco Siddi y Jan Morgenstern | [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/) |
| [Gran Dillama](https://commons.wikimedia.org/wiki/File:Caminandes,_Gran_Dillama_-_Blender_Foundation.webm) | Blender Foundation / Blender Institute | [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/) |
| [Llamigos](https://commons.wikimedia.org/wiki/File:Caminandes_3_-_Llamigos_-_Blender_Animated_Short.webm) | Blender, dirección de Pablo Vazquez, música de Torin Borrowdale y sonido de Sander Houtman | [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/) |

Para comprobar de nuevo los originales ejecuta [Verificar fuente pública de animación](../.github/workflows/verify-open-animation-live.yml). La prueba de Windows descarga unos 160 MB, comprueba las huellas y reproduce cada corto con la DLL de Store. También puedes comprobar solo tamaños y huellas con `dart store/check_catalog.dart` tras resolver las dependencias del repositorio. Si un archivo cambia, revisa la ficha, al autor y las condiciones antes de actualizar su huella. Para incorporar otra obra documenta sus permisos, créditos, URL fija, tamaño y SHA-256. Actualiza la interfaz, las pruebas y los avisos en ambos idiomas.

## Reproducir la compilación

En Windows x64 instala Git, PowerShell 7, Python 3.12, el Flutter de `.fvmrc`, Visual Studio 2022 con desarrollo de escritorio C++ y el SDK de Windows 10 u 11 que incluye MakeAppx. Desde la raíz del repositorio ejecuta lo siguiente.

```powershell
pwsh -NoProfile -File ./store/build.ps1
Get-Content build/microsoft-store/artifacts/audit.json
Get-FileHash build/microsoft-store/artifacts/*.msix -Algorithm SHA256
```

Las variables de identidad del entorno local son opcionales. Sin `GITHUB_RUN_NUMBER` se usa el número 1. Evita reutilizar esa versión para una actualización. Para ejecutar las pruebas de aislamiento en cualquier plataforma basta con `python -m unittest discover -s store -v`.

## Antes de enviar

- [ ] Revisa los [requisitos de Microsoft](https://learn.microsoft.com/en-us/windows/apps/publish/store-readiness-checklist) y sus [políticas](https://learn.microsoft.com/en-us/windows/apps/publish/store-policies). Esta revisión es preventiva. No existe un informe de rechazo para esta versión.
- [ ] Confirma identidad, derechos de distribución, marca, términos de las dependencias nativas y disponibilidad del código fuente correspondiente bajo [AGPL v3](../LICENSE). Conserva el commit y las herramientas de compilación del paquete enviado. Revisa los requisitos de software libre del [acuerdo del desarrollador](https://learn.microsoft.com/en-us/legal/windows/agreements/app-developer-agreement).
- [ ] Abre la política de privacidad publicada en una ventana privada. Incluye la URL en Partner Center. Revisa los textos, capturas y explicaciones de `runFullTrust` de la [ficha propuesta](microsoft-store-listing.md).
- [ ] Completa la clasificación por edades (IARC), el público, los mercados, el precio y los datos de soporte. Describe fielmente el catálogo y las conexiones opcionales.
- [ ] Instala una copia de prueba del MSIX en Windows limpio. Comprueba inicio, actualización desde la versión anterior si existe, desinstalación, acceso con teclado y Narrador, reproducción sin red y descarga consentida. Ejecuta el [Windows App Certification Kit](https://learn.microsoft.com/en-us/windows/uwp/debug-test-perf/windows-app-certification-kit) y revisa su informe. Las pruebas del ZIP y el empaquetado con MakeAppx cubren solo parte de este proceso.
- [ ] Sube el archivo `.msix` de la identidad reservada, revisa los resultados y confirma el envío manualmente. Añade el enlace público de la tienda al README cuando Microsoft lo publique.
