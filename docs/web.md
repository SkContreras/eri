# Eri en el navegador

Entra en [eri-watch-party.vercel.app](https://eri-watch-party.vercel.app/) desde tu equipo o teléfono. Puedes consultar el catálogo sin registro. Para ver episodios con otras personas o gestionar solicitudes, [descarga Eri para tu sistema](https://eri-watch-party.vercel.app/instalar).

| Página | Función |
| --- | --- |
| [Explorar](https://eri-watch-party.vercel.app/) | Busca un título, filtra por género o recorre tendencias, populares, emisiones, películas y la selección de Eri. Abre una ficha para ver la sinopsis, el año y los episodios disponibles en el catálogo. El botón de escritorio busca el título en tus fuentes de Eri. |
| [Microsoft Store](https://eri-watch-party.vercel.app/tienda) | En `/tienda`, busca por nombre o autor y filtra por categoría. **Añadir a Eri** abre la revisión en Microsoft Store. **Añadir repositorio** abre el índice para elegir varias. Si no se abre, copia la URL del índice o del archivo. |
| [Instalar Eri](https://eri-watch-party.vercel.app/instalar) | En Windows, descarga el instalador que sirve Microsoft o abre la ficha de la tienda. En Linux, elige una versión de GitHub Releases. También puedes [añadir Eri a Discord](https://eri-watch-party.vercel.app/instalar#discord). |
| [Extensiones](https://eri-watch-party.vercel.app/extensiones) | Busca por nombre, autor o dominio y filtra por idioma o tipo. Instala desde la app o descarga el archivo sin registrarte. Inicia sesión para consultar **Instaladas** y **Mi cuenta**. |
| [Mis listas](https://eri-watch-party.vercel.app/listas) | Inicia sesión para ver **Favoritos**, **Historial** y **Progreso**. Al entrar se incorporan los guardados del navegador. El marcador de una portada añade o quita el favorito. Puedes consultar listas públicas de AniList por nombre y estado. |
| Enlaces compartidos | Las rutas `/anime/<id>?q=<título>`, `/anime/<id>/<episodio>?q=<título>` y `/post/<id>` abren una página intermedia. Pulsa **Abrir en Eri** para continuar en la aplicación. |
| [Amigos](https://eri-watch-party.vercel.app/amigos) | Escribe el alias o usa un enlace de perfil. La aplicación de escritorio resuelve el perfil y te pide que confirmes el envío de una solicitud. |
| [Unirse a sala](https://eri-watch-party.vercel.app/sala) | Abre el enlace que recibiste y confirma en la aplicación. Si el navegador te pregunta, permite abrir Eri. Si recargas la página y la invitación desaparece, vuelve al enlace original. |

Los títulos y portadas del catálogo provienen de AniList. Algunas sinopsis están en inglés. Si el proveedor no responde, la selección de Eri permite seguir explorando y la web ofrece reintentar. Consulta [la política de privacidad](politica-de-privacidad.md).

## Cuenta y extensiones

Entra con Google o Discord en el [catálogo](https://eri-watch-party.vercel.app/extensiones) o en [GitHub Pages](https://skcontreras.github.io/eri/extensiones/). En la versión de Eri con sincronización automática entra con la misma cuenta en **Ajustes → Cuentas vinculadas**. La web muestra las versiones reconocidas por el último informe de cada equipo. Para instalar, Eri coteja el identificador y la huella SHA-256 con su catálogo local y pide confirmación. Si tienes una versión anterior, sigue la [guía para importar el archivo](extensiones.md).

**Mi cuenta** permite editar preferencias, ver los servicios asociados y desvincularlos. Para autorizar un servicio nuevo se abre la aplicación. El acceso a la cuenta de Eri dura la sesión de la pestaña. Los archivos descargados se quedan en cada equipo.

## Apariencia

Pulsa el botón de configuración junto a tu cuenta. Elige 4, 6 u 8 columnas, una paleta y un acento. La cuadrícula usa el ancho disponible y conserva la proporción de las portadas. Las pantallas estrechas muestran menos columnas. Los carruseles y las tarjetas de extensiones conservan su distribución.

La web lee los ajustes de `localStorage` antes del primer renderizado y los actualiza al cambiar los controles. Al iniciar sesión se recupera la apariencia de tu cuenta. La paleta automática sigue el diseño de cada página y la ilustración activa en escritorio. Elige un tema fijo para conservar los colores. **Restablecer valores por defecto** devuelve las seis columnas, la paleta automática y el acento original.

## Enlaces compartidos

- Un perfil tiene la ruta `/u/alias`. El servidor prepara las etiquetas Open Graph con el alias validado y arte de Eri. La existencia de la cuenta, sus fotos y sus contactos se consultan en la aplicación con acceso a Comunidad.
- Una sala por Internet utiliza `/sala#ERI2.…`. El navegador extrae el fragmento, lo retira de la barra de direcciones y prepara el enlace de escritorio. El sitio acepta también el formato anterior `/#ERI2.…`. La tarjeta pública es común a las salas para que las vistas previas no divulguen el código ni el episodio.
- El instalador de Windows y el lanzador de Linux registran `sameeri://` para el usuario del equipo. La aplicación en ejecución recibe estas acciones a través de una conexión local autenticada. Las rutas incluyen `u`, `amigos`, `sala`, `anime`, `post`, `music`, `accounts`, `discord`, `extension` y `extensiones`. Los enlaces de extensiones se procesan fuera del chat. Los códigos de vinculación de una biblioteca quedan fuera de este flujo.
- Los botones de [Discord](discord.md) abren una página HTTPS. Una ficha de anime con `abrir=1`, un acceso temporal `ERID1` o una vinculación `ERIG1` intentan abrir Eri una vez y conservan el botón manual. El navegador puede pedir confirmación. Las invitaciones privadas `ERI2` siempre esperan una pulsación. La vinculación de un servidor requiere confirmación en la aplicación.
- La edición portátil puede utilizar las opciones de pegado en la aplicación. En Linux la migración automática de accesos directos conserva cualquier lanzador modificado a mano.

## Tienda de extensiones

Al compilar, [build_extensions.mjs](../tools/watch_party/build_extensions.mjs) crea las tarjetas desde `index.json`, copia los iconos locales y comprueba cada SHA-256 contra el archivo del repositorio. Omite las entradas para adultos y el proveedor interno. Si cambia un script, actualiza también el índice y vuelve a publicar la web. Las tarjetas no ejecutan esos archivos.

- `sameeri://extensiones/ORG/REPO` consulta el índice de la rama `main` en GitHub. **Guardar** recuerda la URL en el equipo.
- `sameeri://extensiones/ORG/REPO/PAQUETE/SHA256` solo permite revisar la versión que coincide con la huella de la tarjeta. Si una publicación quedó desactualizada, el usuario debe actualizar la web o revisar el repositorio completo.
- El paquete de Microsoft Store necesita el receptor nuevo. Si Windows abrió la otra edición, selecciona la aplicación de Store para el protocolo `sameeri` o usa la URL. La ayuda de la web conserva la importación individual para ediciones anteriores.

## Publicación en GitHub Pages

La [web del repositorio](https://skcontreras.github.io/eri/) incluye la [página de instalación](https://skcontreras.github.io/eri/instalar/), el catálogo, Extensiones, Mis listas, Amigos y Unirse a sala. Los guardados locales pertenecen al navegador y al sitio donde se crearon. Para compartir perfiles, salas, títulos, episodios y publicaciones, la aplicación conserva los enlaces de Vercel.

Ejecuta `node tools/watch_party/build_pages.mjs` para generar el sitio en `build/eri-pages`. Conserva las páginas de privacidad y condiciones al actualizar `gh-pages`. Comprueba el catálogo con cuenta en `/eri/extensiones/`, el acceso a Microsoft Store en `/eri/tienda/` y las huellas de `packages/index.json` antes de publicar.

El retorno de [AniList en escritorio](cuentas-vinculadas.md#vincular-anilist-en-escritorio) se genera en `anilist/index.html` con el script y los estilos integrados y sus huellas CSP. Para verificarlo, prepara las dependencias con `flutter pub get`, deja libre el puerto local 49328 y ejecuta `node tools/watch_party/verify_anilist.mjs` sobre el sitio generado o agrega `--live` para probar GitHub Pages. Usa `playwright-core`, Chromium y Dart. Puedes indicar las rutas de sus ejecutables con `ERI_CHROMIUM` y `ERI_DART`. La prueba usa una autorización ficticia con el receptor real y no accede a cuentas.

## Desarrollo y publicación en Vercel

Se usa [tools/watch_party/invite](../tools/watch_party/invite), con los recursos compartidos de [assets/community](../assets/community). Necesitas Node 24 o posterior e ImageMagick 7 para preparar el sitio. Desde la raíz del repositorio, ejecuta lo siguiente.

```sh
node tools/watch_party/build_web.mjs
node --test tools/watch_party/test_invite.mjs tools/watch_party/test_share.mjs tools/watch_party/test_discord.mjs tools/discord/test_configure.mjs
node tools/watch_party/serve_web.mjs
```

La vista local está en `http://127.0.0.1:4318`. Para la comprobación de extremo a extremo, instala `playwright-core` en el entorno de pruebas y establece `ERI_CHROMIUM` con el ejecutable de Chromium antes de ejecutar `node tools/watch_party/verify_web.mjs` en otra terminal. Para verificar la web publicada, define `ERI_WEB_URL=https://eri-watch-party.vercel.app`. La prueba usa una lista pública simulada y un código aleatorio sin una sala asociada.

Comprueba también la tienda con `node tools/watch_party/test_store_browser.mjs`. La prueba acepta `ERI_WEB_URL` con el prefijo de proyecto `/eri/` para verificar Pages.

Con el mismo servidor local, ejecuta `node tools/watch_party/test_catalog_browser.mjs` para comprobar los guardados simultáneos en dos pestañas, la paginación, el historial, la recuperación tras un error y las tres rutas compartidas. Esta prueba usa un contexto de navegador temporal y respuestas simuladas de AniList.

Publica **solo el contenido de** `build/eri-web` como raíz del proyecto de Vercel sin plantilla de framework. Incluye los recursos optimizados, rutas, cabeceras, la función de vista previa de perfil y el [servicio de comandos de Discord](discord.md) en `/api/discord`. Solo Vercel ejecuta esa función. GitHub Pages sirve las páginas estáticas de catálogo, instalación y acceso. Prueba primero las rutas de la tabla y una ruta de alias en una vista previa. En un dominio distinto, ajusta `origin` en [links.js](../tools/watch_party/invite/links.js), las URLs de las etiquetas sociales de [index.html](../tools/watch_party/invite/index.html) y `ERI_PARTY_SITE` en la compilación de escritorio. El catálogo usa la URL del proyecto y la clave publicable de Supabase en `account.js`. Actualiza también la política de contenido de `vercel.json` si cambias de proyecto. Mantén las claves privadas fuera de la web.

Para habilitar las cuentas en una instancia propia usa Supabase Auth con Google y Discord, habilita Vault y aplica en orden las migraciones [de cuenta](../supabase/migrations/20261220050217_account_preferences.sql), [de preferencias de pantalla](../supabase/migrations/20261220051959_portable_display_settings.sql) y [de biblioteca](../supabase/migrations/20261220055809_account_library.sql). En **Authentication → URL Configuration** permite las direcciones de retorno exactas de los dos catálogos y del cliente de escritorio.

- `https://eri-watch-party.vercel.app/extensiones`
- `https://skcontreras.github.io/eri/extensiones/`
- `http://127.0.0.1:49327/eri/auth`

Ejecuta `node tools/watch_party/test_extensions_browser.mjs` con el servidor local en marcha. Usa `ERI_EXTENSIONS_URL` para probar otra copia. La prueba intercepta las solicitudes de Supabase y comprueba el flujo PKCE, el archivo descargado y la cuenta con dos equipos ficticios. Para probar el aislamiento de usuarios y la revocación de sesiones en una base de prueba usa [account_test.sql](../tools/community/account_test.sql) y [library_test.sql](../tools/community/library_test.sql).

Con Dart, Chromium y Playwright disponibles, ejecuta `node tools/watch_party/test_library_browser.mjs` desde la raíz. Utiliza datos ficticios para abrir en el navegador una biblioteca cifrada por la aplicación y comprobar en Dart los cambios realizados en la web. Para el sitio de proyecto establece `ERI_WEB_URL` en la URL base terminada en `/eri/`.

## Recursos

Consulta los [archivos y las instrucciones de generación de las ilustraciones](community-art.md). Las imágenes de los perfiles de usuarios se gestionan por separado desde [Comunidad](community.md).
