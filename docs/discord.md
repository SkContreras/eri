# Eri en Discord

[**Añadir Eri a Discord**](https://discord.com/oauth2/authorize?client_id=1581540769599193150&integration_type=1&scope=applications.commands) · [Descargar Eri](https://eri-watch-party.vercel.app/instalar) · [Probar con Frieren, episodio 4](https://eri-watch-party.vercel.app/anime/154587/4?q=Sousou%20no%20Frieren)

La instalación personal permite escribir `/eri`. Compartir lo que ves es opcional y se configura por separado en Eri para Windows o Linux. Las salas pertenecen a [Watch Party](watch-party.md#invitar-por-discord). Cada participante usa su propia fuente de vídeo.

## Probar los comandos

Abre **Añadir Eri a Discord**, elige tu cuenta y autoriza `applications.commands`. Después escribe `/eri ayuda`. Las respuestas se muestran solo a quien ejecuta el comando. Discord puede limitar las aplicaciones externas en algunos canales.

| Comando | Qué hace |
| --- | --- |
| `/eri anime` | Escribe tres letras en **anime** para ver sugerencias. Elige la serie para ver la portada, la imagen panorámica y la sinopsis disponibles. Pulsa **Ver anime** para abrirla. |
| `/eri episodio` | Elige el anime y escribe **numero**, por ejemplo `4`. El resultado ofrece la ficha y el episodio. |
| `/eri sala` | En un servidor muestra las salas públicas o con solicitud que tienen lugar. Elige **Unirse** o **Solicitar unirse** junto al número de sala. En mensajes directos ofrece la página de salas. |
| `/eri instalar` | Ofrece el instalador web, Microsoft Store y las versiones de Linux. |
| `/eri ayuda` | Explica los pasos para abrir una serie y compartir una sala. |

Para evitar confundir temporadas, elige una sugerencia con su año. Si escribes el título libremente, Eri informa cuando usa la primera de varias coincidencias. Cuando coincide el título original y el año, Eri busca la sinopsis en español en TMDB. Si falta, usa la descripción de AniList en el idioma disponible. Las imágenes dependen de cada ficha.

Al pulsar el enlace de Discord, el navegador intenta abrir Eri una sola vez. Puede pedir confirmación. Si se queda en la web, pulsa el botón de apertura o **Instalar Eri**. La reproducción depende de la disponibilidad de ese episodio en tus fuentes.

## Vincular un servidor

1. Escribe `/eri sala` en el servidor donde quieras compartir tus salas y pulsa **Vincular servidor**. Hazlo desde tu propia respuesta privada.
2. Confirma en Eri que los cuatro dígitos coinciden. Puedes guardar un nombre local. Si han pasado diez minutos, vuelve a ejecutar el comando.
3. Eri recuerda un servidor por perfil en este equipo. Vincular otro reemplaza la selección. Para retirarla, ve a **Ajustes → Cuentas vinculadas → Actividad en Discord → Desvincular servidor**.
4. Con tu actividad de Discord activa, abre una sala por Internet y reproduce un episodio. En **Watch Party → Acceso desde Discord**, elige **Pública** o **Con solicitud**. Comprueba que se muestre **Visible en /eri sala**.
5. Los participantes usan `/eri sala` dentro del mismo servidor. **Actualizar** vuelve a consultar a los anfitriones. El listado muestra cuatro salas por página, hasta cuarenta por consulta. Una sala cerrada, llena u oculta deja de responder. Los enlaces anteriores pueden seguir visibles en Discord, pero dejan de admitir visitas.

Cada anfitrión vincula su propio perfil. Los invitados solo necesitan el comando y una versión compatible de Eri. El directorio muestra las salas de Eri que sus anfitriones deciden compartir. La actividad de Discord y los enlaces que alguien reenvíe también pueden verse fuera del servidor. Para decidir quién entra, usa **Con solicitud**. Guarda las invitaciones privadas para personas de confianza.

## Probar la actividad sin publicarla

En **Ajustes → Cuentas vinculadas → Actividad en Discord**, abre **Vista previa de Discord**. La muestra usa *Sousou no Frieren*, temporada 1, episodio 4, en el minuto 7:48 de 24:00. Puedes cambiar de modo aunque tengas la publicación desactivada. Para ver los botones activa los ajustes de título y botones. El ejemplo usa datos locales y carece de una invitación válida.

Para compartir una reproducción real, abre Discord de escritorio en el mismo equipo, activa **Mostrar actividad en Discord** en Eri y permite la actividad en tus preferencias de Discord. Para mostrar accesos, activa también **Mostrar título, episodio y progreso** y **Mostrar botones en Discord**. Al reproducir, el panel del reproductor muestra la última actividad enviada. La vista de otra cuenta permite comprobar cómo la presenta Discord.

[Discord admite dos botones de actividad](https://docs.discord.com/developers/discord-social-sdk/development-guides/setting-rich-presence). Eri elige los accesos según el episodio y la visibilidad de tu sala.

| Mientras ves un episodio identificado | Primer botón | Segundo botón |
| --- | --- | --- |
| Sin sala, sala oculta o completa | Ver anime | Ver episodio |
| Sala con aprobación | Solicitar unirse | Ver episodio |
| Sala pública | Unirse a la sala | Ver episodio |

En una sala compartida, **Ver episodio** también da acceso a **Ver anime** en la página intermedia. Si falta un número fiable, se ofrece la ficha. Si solo se conoce el título, se ofrece la búsqueda. Cuando queda un hueco, puede aparecer **Instalar Eri**. Las descargas locales y la actividad sin título omiten los botones.

## Abrir una sala

1. Crea una sala de **Internet**. Las salas nuevas siempre empiezan ocultas. Usa una versión con estos controles en ambos equipos.
2. Reproduce el episodio y abre **Watch Party → Acceso desde Discord**. Selecciona **Con solicitud** o **Pública**. Mientras la sala tenga plazas, tu actividad podrá mostrar el acceso.
3. Quien ve la actividad confirma la entrada en Eri. En **Con solicitud**, escribe un nombre y espera. El anfitrión ve la solicitud en Watch Party y puede aceptarla o rechazarla. Ese nombre lo eligió el visitante y Discord no lo ha verificado.
4. Para retirar el enlace, elige **Oculta**. Para cerrar el acceso a quienes ya recibieron la invitación, elige **Finalizar sala**.

**Copiar enlace con solicitud** y **Copiar enlace público** respetan el modo activo. La invitación privada da acceso directo, incluso con el modo de aprobación activo. Resérvala para personas de confianza. Si cambias de modo, la sala se llena o dejas de compartir la reproducción, el enlace temporal deja de funcionar. Abre de nuevo la actividad para obtener el vigente.

## Configuración del proyecto

El [visualizador de Discord](https://discord.com/developers/applications/1581540769599193150/rich-presence/visualizer) sirve para ensayar la presentación. La aplicación genera la actividad real desde [DiscordEpisode](../lib/services/discord/discord_episode.dart) y la envía al cliente de escritorio. Para reproducir la muestra en el portal usa el tipo **Watching**, **Details** `Sousou no Frieren` y **State** `T1 · Ep. 4 · Reproduciendo`. Los dos enlaces del ejemplo son [Ver anime](https://eri-watch-party.vercel.app/anime/154587?q=Sousou%20no%20Frieren) y [Ver episodio](https://eri-watch-party.vercel.app/anime/154587/4?q=Sousou%20no%20Frieren). Una sala real requiere un enlace temporal emitido por Eri.

El [servidor de Vercel](../tools/watch_party/invite/api/discord.js) valida la firma y la fecha de cada interacción antes de procesarla. La web estática de GitHub Pages ofrece la instalación. El registro de comandos se hace desde una terminal privada del propietario.

1. Configura el ID y la clave **pública** de la aplicación en [discord.js](../tools/watch_party/invite/lib/discord.js). Usa el mismo ID en el cliente. Publica [la web](web.md) con `ERI_DISCORD_READY=0` si la instalación aún no está lista.
2. Guarda `https://eri-watch-party.vercel.app/api/discord` en **General Information → Interactions Endpoint URL** para esta instancia.
3. Ejecuta `node tools/discord/configure.mjs`. Escribe el token del bot únicamente en el indicador oculto. El asistente comprueba la aplicación y su destino, configura la instalación personal y registra solo `/eri`. El token queda fuera del sitio y del repositorio.
4. Usa `node tools/discord/configure.mjs --check` para una verificación de solo lectura. Con la instalación lista, genera las dos webs sin `ERI_DISCORD_READY=0`.

El directorio necesita `ERI_DISCORD_DIRECTORY_KEY` en el servidor de Vercel. Usa una variable sensible con 32 bytes aleatorios codificados como 64 dígitos hexadecimales, diferente en producción y pruebas. No la incluyas en el cliente. Rotarla invalida los vínculos anteriores. `/api/discord-room` canjea las vinculaciones confirmadas y el cliente guarda la credencial en el llavero del sistema. Si el llavero no está disponible, Eri avisa cuando el vínculo solo podrá usarse durante la sesión.

Cada consulta usa el servidor indicado por la interacción firmada de Discord. En un canal temporal de Supabase Realtime, los anfitriones responden a una consulta autenticada con un identificador de un solo uso. La ficha incluye el título, el número de episodio si se conoce, la ocupación y el acceso público temporal `ERID1`. Quedan fuera el código de entrada directa `ERI2`, los mensajes del canal y los datos de cuenta. Se aplica el mismo control de admisión que en la actividad. El directorio usa el socket del anfitrión y se desactiva al ocultar la sala.

## Verificar cambios

```sh
node --test tools/discord/test_configure.mjs tools/watch_party/test_discord.mjs
flutter test test/discord_guild_test.dart test/discord_actions_test.dart test/discord_ipc_test.dart test/discord_playback_test.dart test/discord_settings_test.dart test/room_lobby_test.dart test/discord_room_ui_test.dart
```

La prueba opcional `node tools/watch_party/verify_directory.mjs --online` usa dos anfitriones sintéticos y dos servidores aislados en Supabase Realtime. Verifica las dos modalidades de acceso y la retirada de salas sin enviar mensajes a Discord.

Con el [sitio local](web.md) en marcha, `node tools/watch_party/test_discord_browser.mjs` comprueba las páginas y los enlaces. `dart run tools/watch_party/verify_discord.dart --online` usa dos clientes temporales en Supabase Realtime para comprobar entrada libre, aceptación y rechazo. Añadir `--room` crea una sola sala de prueba, sincroniza dos reproductores simulados, oculta el enlace y cierra la sala. Ninguna de estas pruebas publica actividad en una cuenta de Discord.
