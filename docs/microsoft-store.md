# Eri para Microsoft Store

La edición de Microsoft Store mantiene el catálogo de AniList, la biblioteca, la comunidad, el reproductor, la selección automática de servidores y HLS adaptativo. Las fuentes de reproducción las configura cada usuario. La aplicación empieza sin repositorios guardados ni fuentes de reproducción preinstaladas. El usuario puede abrir un repositorio desde la web o introducir la dirección en Eri. El perfil de Store se mantiene separado del de escritorio.

## Añadir extensiones

La [guía de extensiones](extensiones.md) incluye un ejemplo para probar la búsqueda, las temporadas y la reproducción de MP4 y HLS.

- En la tienda web, **Añadir a Eri** abre la revisión de un archivo. **Añadir repositorio** abre la lista sin instalar nada. La aplicación comprueba que el paquete y la huella SHA-256 coincidan con el índice antes de pedir confirmación.
- **Extensiones → Repositorios** admite un enlace público de GitHub o un índice HTTPS compatible. **Guardar** conserva el enlace. Para aplicar cambios, selecciona extensiones, pulsa **Revisar** y después **Instalar**. Las actualizaciones requieren una confirmación adicional.
- **Ver catálogo** consulta el [repositorio sugerido de Sameeri](https://github.com/SkContreras/eri) solo cuando lo solicitas. **Instalar** comprueba el archivo seleccionado y autoriza esa versión. **Revisar** permite leer el código antes de decidir. Las actualizaciones requieren confirmación. **Agregar fuente** sigue usando el lector local.
- **Extensiones → Tutorial** y **Cómo empezar** en el inicio sin fuentes muestran tres capturas locales. Para regenerarlas en Windows desde el proyecto original, ejecuta `flutter test --dart-define=ERI_MICROSOFT_STORE=true tools/extensions/store_guide_test.dart`. El generador usa un perfil temporal y los archivos del repositorio.
- **Importar archivo JavaScript** permite elegir un archivo local o pegar la URL HTTPS directa del script. Revisa el código y el dominio antes de pulsar **Instalar**.
- **Instalar** autoriza la instalación de un adjunto de una amistad aceptada. Eri comprueba los metadatos y la huella antes de guardarlo. **Revisar código** permite inspeccionarlo previamente. Consulta [cómo compartir extensiones](extension-engine.md#compartir-extensiones).
- Antes de enviar una candidata a Microsoft, declara la descarga y ejecución de JavaScript y revisa la política 10.2.2. La comprobación de integridad y la aprobación del usuario no garantizan la certificación.

## Probar la candidata para Windows x64

1. Abre la ejecución de [Compilar y verificar Sameeri para escritorio](https://github.com/SkContreras/eri/actions/workflows/build-desktop-test.yml) que corresponda al commit deseado. Comprueba que el trabajo **microsoft-store / msix** haya pasado.
2. Descarga el artefacto `sameeri-store-windows-x86_64-test`. Extrae el ZIP interior `sameeri-store-windows-x86_64.zip` con todos sus archivos y abre `sameeri.exe`. La primera ejecución crea el perfil separado `jiruhub-store` y la carpeta vacía de extensiones. El ZIP de escritorio utiliza el perfil `jiruhub`.
3. Comprueba el catálogo de AniList sin añadir fuentes. En **Extensiones → Agregar fuente**, pega la URL de un catálogo público autorizado. Eri identifica tarjetas HTML, microdatos o listas JSON-LD y comprueba una muestra de fichas antes de guardar la fuente. También admite enlaces directos MP4 y HLS. Las páginas que requieren iniciar sesión, ejecutar código remoto para obtener el listado o superar una verificación de acceso pueden ser incompatibles.
4. Prueba **Crear fuente** para editar el lector de una fuente propia. La aplicación conserva la revisión de scripts importados. La edición Store bloquea las extensiones marcadas para adultos. La detección automática de formatos no certifica el contenido ni los permisos de un servicio externo.
5. Verifica una reproducción autorizada con HLS y varios servidores. La calidad y la elección de servidor dependen de las opciones ofrecidas y del rendimiento observado. Las salas no abren por invitación direcciones de catálogos externos arbitrarios.
6. En el ZIP de prueba utiliza **Extensiones → Repositorios**. Con el MSIX instalado prueba también **Añadir a Eri** desde la web, primero con Eri cerrada y luego abierta. Cancela una revisión y comprueba que no haya cambios. Guarda un repositorio, revisa dos paquetes de prueba y confirma su instalación. Vuelve a abrirlo para comprobar las actualizaciones.

## Preparar y verificar el MSIX

El [flujo de la Store](../.github/workflows/microsoft-store.yml) compila en paralelo con el instalador normal. [La preparación](../store/stage_store.py) crea un proyecto limpio. El lector genérico se incluye en ambos proyectos. Solo escritorio incorpora los adaptadores, el índice y las reglas específicas de cada sitio. Las noticias conservan su configuración estática, independiente del reproductor.

Para repetir la compilación en Windows desde la raíz del repositorio, usa PowerShell 7, el SDK de Windows y la versión de Flutter de `.fvmrc`. Elige una carpeta nueva en cada ejecución.

```powershell
$stage = Join-Path $env:TEMP ("eri-store-" + [guid]::NewGuid())
$env:GITHUB_SHA = git rev-parse HEAD
$env:GITHUB_REF_NAME = git branch --show-current
python -B store/stage_store.py $stage
& "$stage/scripts/build-windows.ps1" -MicrosoftStore
```

El empaquetador rechaza el ZIP de escritorio y comprueba la edición, el commit, la arquitectura, el perfil y las fuentes. El flujo arranca el ZIP de la Store y compara por SHA-256 cada archivo con el MSIX temporal de MakeAppx. Los artefactos de Actions contienen únicamente el ZIP para pruebas y su suma. La firma y el envío a Partner Center son procesos separados.

En una copia local del mismo commit de `main`, con Python 3.11 o posterior, GitHub CLI y el SDK de Windows o el [SDK MSIX de Microsoft](https://github.com/microsoft/msix-packaging), ejecuta estos comandos. Sustituye `ID` por el número de ejecución del flujo de escritorio.

```bash
python3 -B -m unittest discover -s store
python3 -B store/local_msix.py --validate-only --run ID
python3 -B store/local_msix.py --run ID
```

- La validación usa una identidad de prueba. El último comando lee la [identidad de Partner Center](https://partner.microsoft.com/dashboard/apps-and-games/overview) desde `~/.config/eri-msix/identity.json`. Mantén el archivo en privado. Debe incluir `Name`, `Publisher`, `PublisherDisplayName`, `DisplayName` y `PackageFamilyName` de la misma reserva.
- Para utilizar el ZIP ya descargado, sustituye `--run ID` por `--archive RUTA/sameeri-store-windows-x86_64.zip` y conserva la suma `.sha256` junto al ZIP. El empaquetador verifica la revisión, la rama, la arquitectura, la versión y los archivos requeridos. Rechaza las compilaciones normales de escritorio y las de la biblioteca antigua.
- El resultado, la suma SHA-256 y `audit.json` quedan en `~/Descargas/Eri-Partner-Center/1.1.20.0/`. Repetir el comando comprueba el contenido de un MSIX existente. Elige `--output` con otra carpeta para conservar dos candidatas de la misma versión.
- La aplicación informa `0.1.20+20`. Para el contenedor, la versión mayor se incrementa en uno y el cuarto campo se reserva a Microsoft. Así, `0.1.20` corresponde a `1.1.20.0` según los [requisitos de numeración](https://learn.microsoft.com/en-us/windows/apps/publish/publish-your-app/app-package-requirements).
- Para actualizar solo el paquete de la Store, añade `--store-build 30` al comando de empaquetado. Con Sameeri `0.1.29+29` se genera el MSIX `1.1.30.0`. El ZIP conserva la versión de la aplicación y se comprueban su versión y su commit. En cada envío usa un número superior al último de Partner Center. Si ya enviaste `1.1.30.0`, usa al menos `--store-build 31` para la siguiente actualización de la serie `1.1`.

## Antes de un eventual envío

La preparación local no envía paquetes a Microsoft. Comprueba la versión ya registrada en la reserva, la clasificación por edades, las capturas, la [ficha propuesta](microsoft-store-listing.md), el uso de extensiones y las autorizaciones de distribución. Revisa las [políticas de Microsoft Store](https://learn.microsoft.com/en-us/windows/apps/publish/store-policies), las [licencias](../LICENSE) y la [privacidad de la aplicación completa](politica-de-privacidad.md). El resultado de MakeAppx solo comprueba el paquete. La certificación depende de Microsoft.

La biblioteca de demostración y sus pruebas quedan separadas en `lib/store` y `store/build-legacy-library.ps1`. Su [documentación histórica](https://github.com/SkContreras/eri/blob/1c24e562a88572379255a9d73f5f322061575645/docs/microsoft-store.md) corresponde al proyecto anterior.
