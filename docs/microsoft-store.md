# Probar Eri para Microsoft Store

La candidata 0.1.18 comparte el ejecutable de Windows de Sameeri. El instalador EXE y el MSIX se preparan a partir de **un único ZIP de escritorio**. Ambos incluyen Inicio, Animes anunciados, episodios, música, descargas, extensiones, perfiles y comunidad. En las instalaciones con identidad de paquete, Microsoft Store administra las actualizaciones. El nombre reservado que muestra Windows puede diferir del nombre de la aplicación.

## Probar la aplicación en Windows x64

1. Abre la ejecución de [Compilar y verificar Sameeri para escritorio](https://github.com/SkContreras/eri/actions/workflows/build-desktop-test.yml) que corresponda a la revisión de `main`. Comprueba que Windows, Linux y la validación del MSIX estén en verde.
2. Descarga y extrae `sameeri-windows-x86_64-test`. Para revisar la interfaz sin sustituir el instalador, extrae también `sameeri-windows-x86_64.zip` y abre `sameeri.exe` con todos sus archivos. La edición portátil puede utilizar el perfil del usuario de Windows. Usa otra cuenta de Windows si necesitas aislar la prueba.
3. Para probar la instalación, ejecuta `sameeri-0.1.18-windows-x64-autosetup.exe`. Comprueba el inicio, los enlaces de invitación y la conservación del perfil. Para reproducir el caso de alto uso de CPU, sigue las [pruebas de Windows](pruebas/cpu-windows/README.md).
4. Abre **Inicio → Animes anunciados**. Comprueba que un clic en un anuncio abre su ficha y que las series disponibles mantienen la navegación normal. Prueba también una lista HLS, el cambio de servidor y el reproductor de música.

El paquete local para Partner Center queda sin firmar. Para probar la aplicación usa el EXE o el ZIP. Para comprobar la instalación como paquete se necesita una firma de prueba de confianza o un canal de prueba de Microsoft.

## Preparar y verificar el MSIX

El [flujo de escritorio](../.github/workflows/build-desktop-test.yml) guarda el commit y la versión en `build-info.json`. Tras instalar el EXE en Windows, el flujo compara por SHA-256 cada archivo instalado con su original en el ZIP. Después, el [flujo de validación](../.github/workflows/microsoft-store.yml) recibe el mismo ZIP, genera un MSIX temporal con MakeAppx y compara por SHA-256 todos los archivos, incluidos `sameeri.exe`, `data/app.so`, las bibliotecas nativas, los recursos y las extensiones. La única información añadida corresponde al manifiesto y a los metadatos del contenedor. El MSIX temporal se elimina al terminar.

En una copia local del mismo commit de `main`, con Python 3.11 o posterior, GitHub CLI y el SDK de Windows o el [SDK MSIX de Microsoft](https://github.com/microsoft/msix-packaging), ejecuta estos comandos. Sustituye `ID` por el número de ejecución del flujo de escritorio.

```bash
python3 -B -m unittest discover -s store
python3 -B store/local_msix.py --validate-only --run ID
python3 -B store/local_msix.py --run ID
```

- La validación usa una identidad de prueba. El último comando lee la [identidad de Partner Center](https://partner.microsoft.com/dashboard/apps-and-games/overview) desde `~/.config/eri-msix/identity.json`. Mantén el archivo en privado. Debe incluir `Name`, `Publisher`, `PublisherDisplayName`, `DisplayName` y `PackageFamilyName` de la misma reserva.
- Para utilizar el ZIP ya descargado, sustituye `--run ID` por `--archive RUTA/sameeri-windows-x86_64.zip` y conserva la suma `.sha256` junto al ZIP. El empaquetador verifica la revisión, la rama, la arquitectura, la versión y los archivos requeridos. Rechaza compilaciones de la biblioteca antigua.
- El resultado, la suma SHA-256 y `audit.json` quedan en `~/Descargas/Eri-Partner-Center/1.1.18.0/`. Repetir el comando comprueba el contenido de un MSIX existente. Elige `--output` con otra carpeta para conservar dos candidatas de la misma versión.
- La aplicación informa `0.1.18+16`. Para el contenedor, la versión mayor se incrementa en uno y el cuarto campo se reserva a Microsoft. Así, `0.1.18` corresponde a `1.1.18.0` según los [requisitos de numeración](https://learn.microsoft.com/en-us/windows/apps/publish/publish-your-app/app-package-requirements).

## Antes de un eventual envío

La preparación local no envía paquetes a Microsoft. La candidata sigue en revisión. Comprueba la versión ya registrada en la reserva, la clasificación por edades, las capturas, la [ficha propuesta](microsoft-store-listing.md), el uso de extensiones y las autorizaciones de distribución. Revisa las [políticas de Microsoft Store](https://learn.microsoft.com/en-us/windows/apps/publish/store-policies), las [licencias](../LICENSE) y la [privacidad de la aplicación completa](politica-de-privacidad.md). El resultado de MakeAppx solo comprueba el paquete. La certificación depende de Microsoft.

La biblioteca de demostración y sus pruebas quedan separadas en `lib/store` y `store/build-legacy-library.ps1`. Su [documentación histórica](https://github.com/SkContreras/eri/blob/1c24e562a88572379255a9d73f5f322061575645/docs/microsoft-store.md) corresponde al proyecto anterior.
