# Compartir en Discord desde Sameeri

En una sala, pulsa **Invitar por Discord**. Para recomendar un anime o un episodio, abre **Compartir** y elige **Compartir por Discord**.

| Si quieres… | Elige |
| --- | --- |
| Buscar a un amigo en Discord | **Copiar y abrir Discord**. Abre su conversación, pega con Ctrl+V (⌘V en macOS), revisa y pulsa Enter. |
| Abrir directamente un chat | **Ya tengo el enlace del chat**. Pega la dirección del chat privado de Discord o el enlace de un mensaje de ese chat. Pulsa **Copiar y abrir chat** y pega el mensaje en Discord. |
| Mantener abierta tu conversación actual | **Solo copiar**. Vuelve al chat que tenías abierto y pega el mensaje. |

En móviles se abre el menú de compartir del sistema. En escritorio, el destinatario y el envío siempre los confirmas tú en Discord. Sameeri no guarda las direcciones de chat. Cualquier persona que reciba la invitación a una sala podrá intentar entrar.

![Invitación desde el escritorio](screenshots/discord/invitar.png)

[Ver el modo de chat directo](screenshots/discord/chat.png)

## Portadas de anime

El sitio de enlaces de Eri genera la tarjeta de vista previa en el HTML de cada anime y episodio. Consulta AniList por el identificador público y reutiliza los resultados entre episodios de un mismo anime. Si falla la consulta, conserva el enlace para abrir Eri y usa la imagen de Sameeri cuando no tiene una portada válida. Las salas mantienen su tarjeta genérica y su clave privada en el fragmento del enlace. Las publicaciones privadas quedan fuera de la consulta.

Las vistas previas requieren publicar el sitio generado por `tools/watch_party/build_web.mjs` con sus funciones de Vercel. Los enlaces de anime ya compartidos mantienen su formato. [Discord almacena las vistas previas en caché durante unos 30 minutos](https://docs.discord.com/developers/link-previews/overview). El resultado también depende de los permisos del canal y la configuración de vistas previas del cliente.

## Comprobaciones locales

- `node --test tools/watch_party/test_invite.mjs tools/watch_party/test_share.mjs`
- `flutter test test/discord_share_test.dart test/watch_party_dialog_test.dart test/community_links_test.dart`

Las capturas muestran el diálogo de Flutter con datos de prueba. Las pruebas de escritorio simulan el navegador y el portapapeles. No envían mensajes a Discord.
