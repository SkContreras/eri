# Ficha propuesta de Eri para Partner Center

Borrador de revisión para la aplicación completa de Windows x64. Usa capturas del mismo commit del [paquete](microsoft-store.md). Comprueba la disponibilidad de los servicios en las regiones seleccionadas y revisa la clasificación por edades antes de enviar.

## Español

**Descripción breve**

Organiza tus series, continúa viendo tus episodios y comparte una sala con amigos.

**Descripción**

Explora fichas de anime, consulta próximos estrenos y guarda títulos para más tarde. Retoma un episodio desde el último punto que viste, administra descargas y marca capítulos como vistos. En la biblioteca de música puedes descubrir temas, crear listas y guardar favoritos.

La aplicación empieza sin fuentes de reproducción preinstaladas. En Extensiones, abre el tutorial con capturas o consulta el catálogo de Sameeri en GitHub. Pulsa Revisar para leer el código o Instalar para autorizar una extensión nueva. También puedes agregar una fuente autorizada mediante su URL o configurar una plantilla. Puedes importar extensiones JavaScript desde un repositorio que elijas, abrir una extensión desde la web o recibirla por chat. Revisa el código y aprueba la instalación solo si confías en su origen. Los catálogos, la reproducción y las descargas dependen de la fuente y de tus permisos para acceder al contenido. Algunas funciones requieren Internet, una cuenta o un servicio externo. Cada participante reproduce el vídeo desde su propia fuente durante una sesión compartida.

## English

**Short description**

Organize your shows, pick up where you left off, and watch with friends.

**Description**

Explore anime details, check upcoming premieres and save titles for later. Resume episodes, manage downloads and mark episodes as watched. Discover theme songs, build playlists and save your favorites.

No playback sources are preinstalled. Under Extensions, open the illustrated tutorial or browse the Sameeri catalog on GitHub. Select Review to inspect the code or Install to authorize a new extension. You can also add an authorized source by URL or configure a template. Import JavaScript extensions from a repository you choose, open one from the website or receive one in chat. Review the code and approve installation only if you trust its source. Catalogs, playback and downloads depend on each source and your rights to access the content. Some features require an internet connection, an account or an external service. Each participant plays video from their own source in shared rooms.

## Notas para la revisión técnica

- El MSIX ejecuta `sameeri.exe` con `runFullTrust`. La aplicación Win32 usa Flutter, mpv, WebView2, el sistema de archivos y almacenamiento local. Incluye plantillas genéricas editables, importación de JavaScript con revisión, enlaces `sameeri:`, acceso a la red, interacción entre usuarios y servicios de terceros.
- Revisar el funcionamiento de los controles de contenido, las extensiones importables, los permisos de descarga, la moderación y la clasificación por edades frente a las [políticas de la tienda](https://learn.microsoft.com/en-us/windows/apps/publish/store-policies). Confirmar que la ficha describa las funciones disponibles en esa versión.
- Comprobar la [política de privacidad](https://skcontreras.github.io/eri/privacidad/), las [condiciones de uso](https://skcontreras.github.io/eri/condiciones/), el contacto de soporte y los avisos de licencia. Aportar al equipo de certificación solo contenido y cuentas de prueba autorizados.
- Comprobar que Inicio, la biblioteca de música y los episodios corresponden a la aplicación de escritorio. En Ajustes, las actualizaciones de la instalación empaquetada corresponden a Microsoft Store.
