# Ficha de Eri para Partner Center

Borrador para la edición de Windows. Revisa el nombre reservado, las traducciones, el contacto y las capturas del mismo commit que vas a enviar.

## Español

**Nombre reservado**

Eri

**Descripción breve**

Organiza tus vídeos en Windows, guarda favoritos y retoma la reproducción donde la dejaste.

**Descripción**

Reúne tus vídeos en una biblioteca personal. Selecciona los archivos que quieras, encuentra un título con el buscador y marca tus favoritos con un corazón. Al volver a abrir Eri, puedes continuar desde la última posición guardada.

La biblioteca y la reproducción de archivos locales funcionan sin cuenta y sin conexión. Si quieres probar el reproductor, abre la muestra incluida. También puedes elegir uno de los tres cortos de Caminandes con licencia abierta. Consulta sus créditos y el tamaño antes de descargarlo desde Wikimedia Commons. Una vez guardado podrás verlo sin conexión.

Al quitar un vídeo personal, el archivo original se conserva en tu equipo.

**Funciones**

- Agrega varios vídeos desde el selector de Windows.
- Busca por título, guarda favoritos y borra el progreso de una película.
- Retoma el último vídeo desde Inicio.
- Descarga de forma opcional tres cortos con sus créditos y licencias.
- Revisa la privacidad y administra tus datos desde la aplicación.

**Texto para las capturas**

| Archivo | Texto |
| --- | --- |
| `es-home.png` | Abre un vídeo de tu equipo o prueba la muestra incluida. |
| `es-library.png` | Busca por título y consulta tus favoritos y el progreso de cada vídeo. |
| `es-sources.png` | Consulta la licencia y el tamaño de un corto antes de descargarlo. |

## English

**Short description**

Organize videos on Windows, save favorites and resume playback where you left off.

**Description**

Build your personal video library. Choose files from your PC, search by title and mark your favorites with a heart. When you return to Eri, pick up from your last saved position.

Your library and local videos work offline without an account. Try the included video sample or explore three openly licensed Caminandes shorts. Review the credits and file size before downloading a short from Wikimedia Commons. Once saved, you can watch it offline.

Removing a personal video from your library leaves the original file on your PC.

**Features**

- Select multiple videos using the Windows file picker.
- Search by title, save favorites and clear individual playback progress.
- Resume your last video from Home.
- Optionally download three shorts with credits and licensing details.
- Review privacy information and manage your data in the app.

**Screenshot captions**

| File | Caption |
| --- | --- |
| `en-home.png` | Open your own videos or try the included sample. |
| `en-library.png` | Search by title and check favorites and playback progress. |
| `en-sources.png` | Review licensing and file size before downloading a short. |

## Datos de la ficha y privacidad

- Comprueba que el nombre coincide con tu reserva. La categoría propuesta es entretenimiento. La interfaz está en español e inglés y la aplicación requiere Windows 10, compilación 19041 o posterior, x64.
- El artefacto `eri-store-capturas-es-en` contiene capturas PNG de los componentes reales a 1366 × 768 con una biblioteca de ejemplo. `AppTile.png` es el icono de 300 × 300. Revisa los [requisitos de imágenes](https://learn.microsoft.com/en-us/windows/apps/publish/publish-your-app/msix/screenshots-and-images) al subirlo.
- La [política en español](../store/privacy.es.txt) y la [versión en inglés](../store/privacy.en.txt) se incluyen en la aplicación. Tras integrar el cambio en `main`, comprueba sin iniciar sesión las URL de [privacidad en español](https://github.com/SkContreras/eri/blob/main/store/privacy.es.txt) y [privacidad en inglés](https://github.com/SkContreras/eri/blob/main/store/privacy.en.txt) antes de usarlas en Partner Center. Si publicas una copia en tu sitio, mantenla sincronizada.
- El [soporte del repositorio](https://github.com/SkContreras/eri/issues) es público. Confirma que es el canal que deseas atender. Para consultas que requieran datos personales, añade un contacto privado que controles antes de solicitar esa información.
- La biblioteca registra en el perfil de Windows las rutas elegidas, el progreso, los favoritos y los identificadores de cortos. La descarga voluntaria comunica al servidor de Wikimedia la IP, el identificador de la aplicación y el nombre del archivo. Revisa estos datos al rellenar las declaraciones de privacidad.

## Notes for certification

No sign-in, subscription, payment, test credentials or external media are required to test local playback.

1. Launch Eri. On Home, choose **Play sample**. The bundled 19-second animation *Atardecer* shows two hot air balloons at sunset and plays offline. Return with the back arrow.
2. Choose **Add videos** (Ctrl+O) to select your own compatible MP4 file. In **My library**, click the heart, play several seconds and return. Use **Resume** on Home. Close and reopen the app to verify persistence.
3. Optional network test. Choose **Add source** (Ctrl+L) and select **Llama Drama**. Review its attribution and download size. Choose **Download and add**. Eri downloads the unmodified, openly licensed short from Wikimedia over HTTPS. After verification it plays offline from **My library**.
4. The URL field only identifies the three built-in works. It never executes a pasted URL or installs extensions. An unknown address keeps the download button disabled. Press Escape to cancel.
5. Open **Privacy and licenses** using the shield icon. Use **More options → Clear library** to remove library data and downloaded copies. User-selected original files remain on disk.

## Opciones de envío

**Justificación de runFullTrust**

Eri es una aplicación de escritorio Win32 desarrollada con Flutter y empaquetada en MSIX. Necesita runFullTrust para ejecutar su proceso nativo de Windows. El proceso abre el selector de archivos, reproduce vídeos locales con libmpv y protege la biblioteca mediante Windows DPAPI. Se ejecuta con los permisos del usuario, sin solicitar elevación ni instalar servicios. Las descargas opcionales son vídeos con licencia abierta. Eri no carga extensiones externas ni se actualiza fuera de Microsoft Store.

**Restricted capability justification**

Eri is a Flutter Win32 desktop application packaged as MSIX. It requires runFullTrust to launch its native Windows process. The process opens the system file picker, plays local videos with libmpv and protects library data with Windows DPAPI. It runs as the current user without elevation or services. Optional downloads are openly licensed videos. Eri does not load external extensions or update itself outside Microsoft Store.
