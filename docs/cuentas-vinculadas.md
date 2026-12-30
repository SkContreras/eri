# Cuentas vinculadas en Eri

Abre **Ajustes → Cuentas vinculadas**. Para consultar las fichas básicas basta con los permisos de catálogo y las fuentes disponibles. AniList y Jikan pueden aportar metadatos públicos sin que el usuario solicite claves.

| Opción | Qué hace | Cómo se desactiva |
| --- | --- | --- |
| AniList | Autoriza el acceso a la lista y al progreso. Antes de guardar el acceso, Eri comprueba la cuenta con la consulta Viewer. | Desvincular cierra el acceso local. Para revocarlo en el proveedor, revisa las aplicaciones autorizadas de AniList. |
| AnimeThemes | Activa las consultas y vincula el servicio para compartir el acceso a tus favoritos musicales. | Desvincula la cuenta o desactiva las consultas. |
| Google o Discord | Recupera automáticamente la biblioteca y los ajustes de esa cuenta. Las amistades pertenecen a su perfil social. | Cerrar sesión detiene las actualizaciones. La actividad de Discord se configura aparte. |
| TMDB mediante Eri | Cuando el servicio está disponible, **Usar Eri** comprueba la conexión y la activa. Eri y TMDB reciben los títulos buscados, los identificadores, el idioma y los filtros. | Desactivar. Los permisos de catálogo e imágenes se mantienen independientes. |
| TMDB personal | En **Ajustes → Avanzado → Integraciones**, guarda una clave v3 o un token de lectura v4 para conectar directamente con TMDB. | Desactivar antes de cambiar al servicio compartido. |

## Qué permisos recibe Sameeri

| Servicio o función | Cómo se autoriza |
| --- | --- |
| Iniciar sesión con Google o Discord | OAuth 2.0 mediante Supabase Auth. Sameeri abre el navegador y usa un código con PKCE para terminar el inicio de sesión. La web también usa PKCE. |
| Vincular AniList | OAuth 2.0 con respuesta de token. En Windows y Linux se vuelve automáticamente desde el navegador. La opción manual sigue disponible. AniList recibe la contraseña en su propia página. |
| Favoritos de AnimeThemes | En Windows inicias sesión en la web oficial de AnimeThemes. En las demás plataformas usas el formulario de Sameeri. La biblioteca local y las búsquedas públicas de música no requieren esta cuenta. |
| TMDB | Servicio de Eri o una clave v3 o token de lectura v4 personal. No requiere que cedas el acceso a tu cuenta de usuario de TMDB. |
| SauceNAO y Yandex Visual Search | Claves de API. Yandex también requiere el identificador de carpeta. |
| Jikan (MyAnimeList), Kitsu, AniSkip, trace.moe e IQDB | Consultas sin vincular tu cuenta. Los servicios de identificación reciben la imagen enviada al buscar. |
| Spotify y YouTube | Enlaces de búsqueda o reproducción. El reproductor integrado de YouTube también puede conectar con YouTube. Sameeri no solicita tus credenciales para esas funciones. |
| Salas y Discord | La sala usa una invitación privada. Compartir en Discord abre un chat y deja el envío en tus manos. La presencia de Discord se configura aparte y se comunica con el cliente de escritorio. Iniciar sesión con Discord no concede permiso para enviar mensajes. |

### Cómo funciona la conexión con AnimeThemes

Sameeri consulta los favoritos en la [API GraphQL de AnimeThemes](https://github.com/AnimeThemes/animethemes-api-docs/blob/main/docs/graphql/intro/index.md) en `https://graphql.animethemes.moe/`. Las solicitudes de cuenta bloquean las redirecciones.

En Windows, **Abrir AnimeThemes** abre la web oficial en una [ventana de WebView2](../lib/data/providers/anime_themes_browser.dart). Selecciona **Login**. Si quieres conservar la sesión al cerrar Sameeri, marca **Remember my login on this device**. WebView2 gestiona las cookies en el perfil local. Sameeri no recibe la contraseña ni sincroniza estas cookies con otros equipos.

En las demás plataformas, el [cliente de Sameeri](../lib/data/providers/anime_themes_account.dart) envía el correo y la contraseña por HTTPS a AnimeThemes. El formulario limpia el campo de contraseña al enviar. [La sincronización](../lib/data/services/anime_themes_sync.dart) guarda la sesión en el almacenamiento seguro del dispositivo. Si usas una cuenta de Sameeri, el acceso puede sincronizarse mediante Supabase Vault. El servidor puede recuperar ese acceso para restaurarlo en otro equipo. La contraseña de AnimeThemes queda fuera del almacenamiento y la sincronización.

La [implementación GraphQL de AnimeThemes](https://github.com/AnimeThemes/animethemes-server-rust/blob/main/src/graphql/mutations/auth.rs) define el inicio de sesión directo. La [documentación de su API JSON](https://github.com/AnimeThemes/animethemes-api-docs/blob/main/docs/jsonapi/intro/authentication/index.md) describe tokens de API de tipo Bearer. Estas fuentes no documentan un flujo OAuth 2.0 para que clientes externos soliciten permisos de lectura y escritura sobre los favoritos de GraphQL.

[Ver el formulario con la paleta de Música](screenshots/salas/animethemes.png) · [Ver el cambio de paleta de las salas](salas-paleta.md)

## Guardado automático de la cuenta

1. Entra con la misma cuenta de Google o Discord en cada equipo. La app combina tus favoritos, historial y progreso con la biblioteca de la cuenta. Si otra persona usa el equipo, crea un perfil separado para su cuenta.
2. Vincula AniList, TMDB o AnimeThemes en la app. Para TMDB se guarda la elección de servicio o la credencial de lectura que ya admite Eri. Si un proveedor caduca tu sesión, vuelve a autorizarla.
3. Entra con la misma cuenta en el [catálogo de extensiones](https://eri-watch-party.vercel.app/extensiones). En **Instaladas** elige un equipo y en **Mi cuenta** revisa los servicios o cambia los ajustes. Las nuevas vinculaciones se autorizan en la app. Al desvincular desde la web, los equipos conectados retiran el acceso en su próxima actualización. Si necesitas revocar una autorización en el proveedor, hazlo también en ese servicio.

Al conectar un equipo por primera vez tienen prioridad los datos de la cuenta. Mientras está en primer plano, la aplicación agrupa los cambios durante dos segundos, consulta la cuenta cada minuto y vuelve a comprobarla al regresar. Si se edita el mismo ajuste en paralelo, se conserva el cambio que ya se guardó en la cuenta. El catálogo muestra el último informe de cada equipo, con las extensiones que coinciden con el catálogo oficial incluido en esa versión.

Se guardan la densidad, la paleta, el acento, el idioma, el tema de Android, el formato de la lista de episodios, la lectura de manga, la rotación y el intervalo del carrusel, el número de recomendaciones, las animaciones, la reproducción y duración de avances, los spoilers, las opciones de AniSkip, el seguimiento de AniList, el permiso de AnimeThemes y la reproducción automática de música. Las descargas, las rutas, la configuración de red y las fuentes personalizadas son locales.

Al cerrar sesión se conserva el perfil local, incluidos los accesos de terceros. Desvincula los servicios antes de dejar un equipo compartido. Si pausaste los ajustes en la versión anterior, se respeta tu elección y puedes reanudarlos en Cuentas vinculadas. La biblioteca se recupera igualmente.

## Almacenamiento por perfil

La aplicación guarda las credenciales de AniList y TMDB personal en el llavero del sistema. Al iniciar, intenta migrar las entradas antiguas. Verifica la escritura antes de sustituir el valor por una referencia aleatoria. Si falla la migración, el valor anterior sigue en su ubicación original hasta que se complete. Si falla el llavero, una cuenta nueva puede usarse durante la sesión. Si ya hay una credencial guardada en el llavero, Eri conserva la referencia original hasta que se pueda verificar el reemplazo o el usuario elija olvidarla. La sección de cuentas muestra un aviso y permite olvidar la entrada. Desvincular elimina la referencia e intenta borrar la entrada del llavero. Si estaba bloqueado, la entrada huérfana puede requerir limpieza en el sistema.

## Iniciar sesión con Google o Discord

Eri comprueba el acceso al llavero antes de abrir el navegador predeterminado. Cuando autorizas el acceso, la aplicación recibe la respuesta en tu equipo, guarda la sesión y comprueba que puede recuperarla. El navegador confirma el inicio de sesión al finalizar.

Si aparece un aviso sobre el llavero en Linux, desbloquea el llavero de tu sesión y abre Eri desde el menú de aplicaciones. Una sesión de D-Bus aislada puede dejar la aplicación sin acceso al servicio de secretos del escritorio. Si hay otro intento en curso, cancélalo antes de volver a entrar. Evita compartir capturas de la dirección de retorno.

## Vincular AniList en escritorio

Pulsa **Conectar AniList** y autoriza **Sameeri Desktop** en el navegador. Sameeri valida la cuenta y cierra el diálogo automáticamente. Si caduca el permiso o el puerto local está ocupado, puedes reintentar o elegir **Vincular manualmente**. Solo **Pegar y vincular** lee el portapapeles.

Windows y Linux usan el [flujo OAuth de AniList](https://docs.anilist.co/guide/auth/implicit) con el cliente público `62151`. AniList toma la dirección de retorno `http://127.0.0.1:49328/eri/anilist` de la configuración del cliente. Incluir también `redirect_uri` en la solicitud provoca el error `unsupported_grant_type` al iniciar sesión.

Durante tres minutos como máximo, un receptor local comprueba la ruta, el origen y el valor de `state` de ese intento. La página borra el fragmento de la URL y lo entrega por POST local. El cliente móvil y el manual siguen separados. Para una compilación propia puedes indicar `--dart-define=SAMEERI_ANILIST_DESKTOP_CLIENT_ID=ID_PUBLICO` y registrar la misma dirección de retorno.

En **Mi biblioteca**, los títulos y portadas de AniList tienen prioridad. Las coincidencias por título agrupan las fuentes en pantalla. Verifica la vinculación antes de sincronizar el progreso de una fuente sin identificar. Las temporadas con identificadores distintos se mantienen separadas.

## Preparar TMDB en el servidor

El inicio de sesión de una persona en TMDB sirve para acceder a datos de su cuenta. Las consultas de metadatos requieren [autenticación de la aplicación](https://developer.themoviedb.org/docs/authentication-application).

1. Antes de habilitar el servicio compartido, confirma con TMDB que la licencia de la aplicación admite el uso propuesto. Incluye un [logotipo aprobado y el aviso de atribución](https://developer.themoviedb.org/docs/faq) en los créditos. El aviso de texto ya está en Ajustes. Verifica también las condiciones de conservación de datos.
2. Despliega la carpeta `tools/watch_party/invite` en el proyecto web de Eri. Configura `TMDB_READ_TOKEN` como secreto del servidor. Mantén `ERI_TMDB_ENABLED` sin definir hasta terminar las comprobaciones. No incluyas el token en el cliente, la URL, el historial de comandos ni los registros.
3. Limita el tráfico de `/api/tmdb` en el perímetro del proyecto y controla el presupuesto global. La función solo aplica un límite local por instancia. El endpoint permite peticiones de lectura concretas y rechaza otras rutas, parámetros, redirecciones y credenciales del cliente. No utiliza caché compartida.
4. Prueba primero con `ERI_TMDB_ENABLED=1` en un entorno de prueba. Verifica configuración, búsqueda, temporadas, imágenes, tráileres, pérdida de conexión y respuesta 429. Activa producción únicamente tras completar las verificaciones. Para apagarlo, retira la variable de activación y vuelve a desplegar.

## Pruebas sin credenciales reales

```sh
flutter test test/account_automatic_test.dart test/account_library_test.dart test/account_login_test.dart test/accounts_link_test.dart test/tmdb_format_test.dart test/tracking_data_lifecycle_test.dart
node --test test/tmdb_service.test.mjs
```

MyAnimeList, Trakt y Simkl no tienen conectores de cuenta en esta versión. Jikan consulta información pública y no autoriza cambios en una cuenta de MyAnimeList.
