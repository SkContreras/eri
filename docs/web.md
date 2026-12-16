# Eri en el navegador

Entra en [eri-watch-party.vercel.app](https://eri-watch-party.vercel.app/) desde tu equipo o teléfono. Puedes consultar el catálogo sin registro. Para ver episodios con otras personas o gestionar solicitudes, instala la versión de escritorio desde [GitHub Releases](https://github.com/SkContreras/eri/releases/latest).

| Página | Función |
| --- | --- |
| [Explorar](https://eri-watch-party.vercel.app/) | Busca un título, filtra por género o recorre tendencias, populares, emisiones, películas y la selección de Eri. Abre una ficha para ver la sinopsis, el año y los episodios disponibles en el catálogo. El botón de escritorio busca el título en tus fuentes de Eri. |
| [Mis listas](https://eri-watch-party.vercel.app/listas) | La marca de guardado conserva los identificadores en este navegador. Puedes quitar títulos con el mismo botón. También puedes consultar una lista pública de AniList por nombre y estado. La biblioteca cifrada y el historial de la aplicación se mantienen separados. |
| Enlaces compartidos | Las rutas `/anime/<id>?q=<título>`, `/anime/<id>/<episodio>?q=<título>` y `/post/<id>` abren una página intermedia. Pulsa **Abrir en Eri** para continuar en la aplicación. |
| [Amigos](https://eri-watch-party.vercel.app/amigos) | Escribe el alias o usa un enlace de perfil. La aplicación de escritorio resuelve el perfil y te pide que confirmes el envío de una solicitud. |
| [Unirse a sala](https://eri-watch-party.vercel.app/sala) | Abre el enlace que recibiste y confirma en la aplicación. Si el navegador te pregunta, permite abrir Eri. Si recargas la página y la invitación desaparece, vuelve al enlace original. |

Los títulos y portadas del catálogo provienen de AniList. Algunas sinopsis están en inglés. Si el proveedor no responde, la selección de Eri permite seguir explorando y la web ofrece reintentar. Consulta [la política de privacidad](politica-de-privacidad.md).

## Enlaces compartidos

- Un perfil tiene la ruta `/u/alias`. El servidor prepara las etiquetas Open Graph con el alias validado y arte de Eri. La existencia de la cuenta, sus fotos y sus contactos se consultan en la aplicación con acceso a Comunidad.
- Una sala por Internet utiliza `/sala#ERI2.…`. El navegador extrae el fragmento, lo retira de la barra de direcciones y prepara el enlace de escritorio. El sitio acepta también el formato anterior `/#ERI2.…`. La tarjeta pública es común a las salas para que las vistas previas no divulguen el código ni el episodio.
- El instalador de Windows y el lanzador de Linux registran `sameeri://` para el usuario del equipo. La aplicación en ejecución recibe estas acciones a través de una conexión local autenticada. Las rutas admitidas son `u`, `amigos`, `sala` y `anime`. Los códigos de vinculación de una biblioteca quedan fuera de este flujo.
- La edición portátil puede utilizar las opciones de pegado en la aplicación. En Linux la migración automática de accesos directos conserva cualquier lanzador modificado a mano.

## Publicación en GitHub Pages

La [web del repositorio](https://skcontreras.github.io/eri/) incluye el catálogo, Mis listas, Amigos y Unirse a sala. Los guardados locales pertenecen al navegador y al sitio donde se crearon. Para compartir perfiles, salas, títulos, episodios y publicaciones, la aplicación conserva los enlaces de Vercel.

Para actualizar la web del repositorio con los mismos recursos, ejecuta `node tools/watch_party/build_pages.mjs` desde la raíz. El resultado queda en `build/eri-pages`. Copia su contenido sobre la raíz de la rama `gh-pages` sin borrar los directorios `privacidad`, `condiciones` y `legal` ni los recursos de esos documentos. Comprueba las rutas bajo `/eri/` antes de publicar. Las funciones de servidor se despliegan por separado en Vercel.

## Desarrollo y publicación en Vercel

Se usa [tools/watch_party/invite](../tools/watch_party/invite), con los recursos compartidos de [assets/community](../assets/community). Necesitas Node 24 o posterior e ImageMagick 7 para preparar el sitio. Desde la raíz del repositorio, ejecuta lo siguiente.

```sh
node tools/watch_party/build_web.mjs
node --test tools/watch_party/test_invite.mjs tools/watch_party/test_share.mjs
node tools/watch_party/serve_web.mjs
```

La vista local está en `http://127.0.0.1:4318`. Para la comprobación de extremo a extremo, instala `playwright-core` en el entorno de pruebas y establece `ERI_CHROMIUM` con el ejecutable de Chromium antes de ejecutar `node tools/watch_party/verify_web.mjs` en otra terminal. Para verificar la web publicada, define `ERI_WEB_URL=https://eri-watch-party.vercel.app`. La prueba usa una lista pública simulada y un código aleatorio sin una sala asociada.

Con el mismo servidor local, ejecuta `node tools/watch_party/test_catalog_browser.mjs` para comprobar los guardados simultáneos en dos pestañas, la paginación, el historial, la recuperación tras un error y las tres rutas compartidas. Esta prueba usa un contexto de navegador temporal y respuestas simuladas de AniList.

Publica **solo el contenido de** `build/eri-web` como raíz del proyecto de Vercel sin plantilla de framework. Incluye los recursos optimizados, rutas, cabeceras y la función de vista previa de perfil. Prueba primero las rutas de la tabla y una ruta de alias en una vista previa. En un dominio distinto, ajusta `origin` en [links.js](../tools/watch_party/invite/links.js), las URLs de las etiquetas sociales de [index.html](../tools/watch_party/invite/index.html) y `ERI_PARTY_SITE` en la compilación de escritorio. El sitio no necesita credenciales de Supabase.

## Recursos

Consulta los [archivos y las instrucciones de generación de las ilustraciones](community-art.md). Las imágenes de los perfiles de usuarios se gestionan por separado desde [Comunidad](community.md).
