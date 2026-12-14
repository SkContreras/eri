# Política de Privacidad de Eri

> **Actualizado el 13 de diciembre de 2026**
>
> Algunas funciones descritas están en desarrollo.

Esta política describe la aplicación **Eri**, distribuida también como **Sameeri** o **サメeri** por [SkContreras](https://github.com/SkContreras/eri). Las conexiones que realiza dependen de tu plataforma, versión, fuentes y ajustes. Puedes revisar también las [Condiciones del Servicio](./condiciones-del-servicio.md).

## Qué se guarda en tu dispositivo

Eri guarda ajustes, fuentes instaladas, biblioteca, historial, valoraciones, posiciones de reproducción y preferencias para que puedas retomar una serie y personalizar las recomendaciones. También puede almacenar sesiones de servicios vinculados, imágenes y respuestas en caché, registros de diagnóstico y los episodios que decidas descargar.

El historial, los favoritos y los ajustes pueden permanecer entre sesiones. Eri reutiliza datos temporales para evitar repetir consultas y los renueva o descarta según la función. Los archivos que descargues o exportes pueden conservarse aunque cierres la aplicación.

## Qué puede salir de tu dispositivo

Al conectarse a Internet, cada proveedor puede recibir tu dirección IP, la fecha de la conexión, información técnica del cliente y los datos necesarios para responder a la solicitud. Cada proveedor aplica sus propias reglas de conservación y privacidad.

| Cuando utilizas | Datos y finalidad |
| --- | --- |
| Fuentes y extensiones | Las fuentes consultadas reciben búsquedas, identificadores y solicitudes de fichas, imágenes, episodios o descargas. Sus servidores pueden usar cookies o sesiones. En una reproducción entre pares, otros participantes pueden ver tu dirección IP. |
| Catálogo y recomendaciones | Para identificar obras y completar fichas, Eri puede consultar títulos e identificadores en AniList, Jikan, TMDB o Kitsu. Con las recomendaciones en línea activadas, AniList puede recibir hasta veinte títulos del historial o la biblioteca, identificadores y hasta tres géneros o etiquetas derivados de tus preferencias. |
| Seguimiento y música | Si vinculas tu cuenta de AniList, Eri puede leer tu lista y sincronizar favoritos y progreso. Al habilitar AnimeThemes, se consultan temas musicales de la obra elegida. Vincular esa cuenta permite sincronizar favoritos musicales. |
| Avances | Al permitir el reproductor integrado de YouTube, este se conecta a YouTube para cargar y reproducir el vídeo. Los reproductores externos que elijas reciben el recurso necesario para reproducirlo. |
| Identificar anime | Eri prepara la imagen en el dispositivo. Al pulsar **Identificar anime**, envía a trace.moe la imagen procesada o hasta tres fotogramas extraídos del clip. El vídeo completo permanece en el dispositivo. Eri reutiliza resultados durante un máximo de dos minutos. La caché en memoria almacena hasta doce entradas. |
| Actualizaciones | Para comprobar versiones o descargar una actualización, una extensión o el catálogo sin conexión, Eri puede consultar GitHub y los repositorios configurados. |

La consulta de recomendaciones y la sincronización de tu cuenta son funciones independientes. Por ejemplo, desactivar las recomendaciones en línea no desconecta tu cuenta de AniList.

## Perfiles y sincronización entre dispositivos

El perfil original conserva su biblioteca. Los nuevos perfiles separan los favoritos, el historial, los ajustes y el avance en este equipo. Cualquier persona con acceso a la misma sesión del sistema puede seleccionar un perfil local. Las extensiones instaladas se comparten.

La sincronización se activa por perfil en **Ajustes → Perfiles**. Al confirmarla, Eri cifra en el dispositivo el nombre y el color, los favoritos, el historial, las posiciones y los identificadores necesarios para reconocer series y episodios. La copia puede incluir direcciones de fichas, episodios y portadas. Se excluyen los vídeos descargados, los archivos de captura, las cookies y las credenciales de otras integraciones.

Supabase conserva la copia cifrada, su versión, fechas, identificadores derivados y, en la versión con gestión de dispositivos, el nombre de cada equipo y su última conexión. El almacén seguro del sistema guarda el material de acceso local. Eri conserva la copia compartida hasta que se elimine. Al vincular un perfil se combinan los datos y las eliminaciones pueden propagarse a los demás dispositivos.

Quien reciba un **código de sincronización** válido puede vincular un dispositivo, leer, cambiar o borrar la copia. Los códigos nuevos de tipo ERI-P2 se usan una vez y se sustituyen al generar otro. Los códigos anteriores de tipo ERI-P1 siguen siendo reutilizables. Si copias un código, el sistema puede conservarlo en el portapapeles. Revocar un dispositivo corta sus futuras conexiones a esa biblioteca y deja intactos sus datos locales. Desvincular mantiene la copia remota. **Borrar copia de la nube** la elimina junto con los dispositivos y los contactos vinculados directamente a ella.

## Cuenta social, amigos e invitaciones

Cuando están disponibles, **Entrar con Google** y **Entrar con Discord** abren el navegador para autorizar el acceso. El proveedor y Supabase Auth procesan los datos de identidad autorizados, que pueden incluir identificador, nombre, foto y correo electrónico. Eri usa el identificador de cuenta para recuperar el perfil social y conserva los datos de sesión en el almacén seguro. El proveedor no recibe la clave para descifrar la biblioteca. La conexión social es independiente de Discord Rich Presence.

En **Ajustes → Comunidad** puedes activar un perfil social asociado a tu cuenta o a tu biblioteca sincronizada. Supabase almacena por separado el nombre y color que eliges compartir, un código de amistad, solicitudes, amistades y, si lo autorizas, la hora de actividad para indicar si estás en línea. Quien reciba una solicitud verá tu nombre, color y código de amistad. El estado de conexión se comparte solo con amistades aceptadas y se oculta de inicio. Caduca tras unos 100 segundos sin actualizarse.

Las invitaciones entre amigos contienen el acceso de invitado a una sala, se muestran hasta diez minutos o hasta el cierre de la sala y se retiran mediante una limpieza periódica. El código de amistad es distinto del código de sincronización. **Eliminar perfil social** borra la tarjeta, las solicitudes, amistades e invitaciones de esa identidad. **Cerrar sesión** desconecta la cuenta en ese dispositivo. Para solicitar la eliminación del registro de autenticación en Supabase, utiliza el contacto de esta página. Nunca envíes contraseñas ni códigos privados por correo.

## Salas de Watch Party

Cada participante obtiene el vídeo desde su propia fuente. La sala intercambia un identificador de episodio, el estado del reproductor, la posición, la duración, la velocidad y datos técnicos para mantener la sincronía. El progreso individual se guarda en el perfil de cada participante. Si eliges mostrar tu perfil, los participantes de la sala verán tu nombre y color. Cualquier persona con la invitación válida puede entrar mientras haya cupo.

En salas por Internet, Supabase mantiene temporalmente la pertenencia a la sala y su último estado. La sala caduca tras unos 70 segundos sin actividad del anfitrión o al alcanzar seis horas y se limpia periódicamente. Vercel aloja la página de invitación. Al abrirla, recibe la solicitud web y su dirección IP. El código va en el fragmento del enlace. En red local, los participantes se conectan al dispositivo anfitrión. Si usas un servidor propio, su operador gestiona la conexión. Si compartes un enlace por Discord u otra aplicación, ese servicio y los destinatarios tendrán acceso al mensaje.

## Qué comparte Discord Rich Presence

Esta opción está **apagada de inicio** en Linux y Windows. Si la activas, el reproductor integrado se comunica con la aplicación de escritorio de Discord en el mismo equipo. Otras personas pueden ver la actividad según la configuración de tu cuenta de Discord.

En **Ajustes → Siguiendo → Discord Rich Presence** puedes elegir qué compartir.

- **Mostrar actividad en Discord** permite comunicar si estás reproduciendo o has pausado un episodio. La conexión usa el identificador público de la aplicación y el identificador del proceso local.
- **Mostrar título, episodio y progreso** incluye el título, el episodio, la temporada cuando se conoce y los tiempos de reproducción cuando están disponibles. Si desactivas esta opción, se omiten también las portadas. Aún puede verse que estás viendo o has pausado un episodio.
- **Mostrar portada** permite enviar a Discord la dirección pública de una imagen de catálogo admitida. Discord puede solicitar esa imagen al proveedor.
- **Incluir episodios descargados** permite compartir su reproducción. Se excluyen de inicio y se muestran sin portada. Eri omite las rutas de los archivos y las direcciones de reproducción en la actividad.

Al conectar, la biblioteca de comunicación puede recibir en memoria el identificador, nombre de usuario, nombre visible, referencia al avatar y atributos de la cuenta de Discord. La integración de Eri no guarda esos datos en el historial ni los usa para recomendaciones. Conserva en el dispositivo el identificador público de la aplicación y tus preferencias de publicación.

Al desactivar la función, cerrar el reproductor o finalizar el episodio, Eri solicita a Discord que retire la actividad si hay conexión. Esto no borra los datos que Discord ya haya procesado ni las copias que otras personas hayan visto o guardado. Consulta la [Política de Privacidad de Discord](https://discord.com/privacy) para conocer sus controles y plazos.

## Cómo gestionar o eliminar tus datos

1. Revisa los permisos de catálogo, avances, música y seguimiento en **Ajustes**. Usa **Restablecer recomendaciones** para eliminar preferencias aprendidas y **Descargas** para retirar archivos que ya no quieras conservar.
2. Revisa por separado el historial, la biblioteca y los archivos exportados. Antes de eliminar los datos locales de la aplicación desde el sistema, guarda lo que quieras conservar. El borrado local puede ser irreversible.
3. Desconecta las cuentas que ya no uses. Para eliminar datos sincronizados, revocar permisos o ejercer tus derechos ante un proveedor, consulta también los controles de ese servicio.
4. Para solicitar información, corrección o eliminación de datos que pueda tener el proyecto, utiliza el contacto privado que figura a continuación. Indica la función afectada y qué necesitas. Evita incluir contraseñas, credenciales, historiales completos o archivos de vídeo.

## Contacto y cambios

Para consultas sobre Eri o solicitudes de acceso, corrección o eliminación de datos, escribe a [sky.contrerasd@gmail.com](mailto:sky.contrerasd@gmail.com).

Si escribes, el proyecto recibe tu dirección y lo que incluyas en el mensaje para atender tu consulta. Los [informes en GitHub](https://github.com/SkContreras/eri/issues) son públicos. Utiliza el correo para solicitudes que incluyan datos personales.

Las revisiones de esta política se identificarán por su fecha en el repositorio. Podrás consultar el historial de cambios antes de activar nuevas funciones.
