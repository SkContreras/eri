# Política de Privacidad de Eri

> **Actualizado el 31 de diciembre de 2026**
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
| Repositorios de extensiones | Al abrir un repositorio o buscar actualizaciones, el servidor recibe tu dirección IP y la ruta del índice. Revisar o instalar una extensión también le comunica la ruta del archivo. En Windows, **Ver catálogo** consulta GitHub. El tutorial se muestra sin conexión. Guardar u olvidar la dirección se realiza en tu equipo. |
| Fuentes y extensiones | Las fuentes consultadas reciben búsquedas, identificadores y solicitudes de fichas, imágenes, episodios o descargas. Sus servidores pueden usar cookies o sesiones. En una reproducción entre pares, otros participantes pueden ver tu dirección IP. |
| Catálogo y recomendaciones | Para identificar obras y completar fichas, Eri puede consultar títulos e identificadores en AniList, Jikan, TMDB o Kitsu. Si faltan miniaturas, Eri puede consultar el identificador de AniList en ani.zip y cargar las imágenes del episodio desde TheTVDB. Con las recomendaciones en línea activadas, AniList puede recibir hasta veinte títulos del historial o la biblioteca, identificadores y hasta tres géneros o etiquetas derivados de tus preferencias. |
| Seguimiento y música | Si vinculas tu cuenta de AniList, Eri puede leer tu lista y sincronizar favoritos y progreso. Al habilitar AnimeThemes se consultan los identificadores de las obras, filtros, búsquedas, canciones, imágenes y recursos de audio y vídeo que utilices. Vincular esa cuenta permite sincronizar favoritos musicales. |
| Introducción y créditos | AniSkip está activado inicialmente. Cuando hay una coincidencia, Eri consulta los intervalos con el identificador de MyAnimeList, el número de episodio y su duración. Puedes desactivarlo en **Ajustes → Reproducción**. |
| Avances | Al permitir el reproductor integrado de YouTube, este se conecta a YouTube para cargar y reproducir el vídeo. Los reproductores externos que elijas reciben el recurso necesario para reproducirlo. |
| Identificar anime en el equipo | Eri prepara y recorta las imágenes en memoria. En las versiones compatibles de Linux, **En este equipo** reconoce personajes sin enviar la imagen. Al descargar el modelo, Hugging Face y su red de distribución reciben solicitudes de archivos y datos de conexión. El modelo ocupa unos 200 MiB en el equipo y se puede eliminar desde **Personajes**. |
| Identificar anime en línea | **Identificar escena** envía a trace.moe la captura o hasta tres fotogramas del clip. **Identificar personaje** con AnimeTrace envía solo la captura seleccionada a ese servicio. **Buscar con IQDB** envía una captura a IQDB. Cada búsqueda requiere una acción independiente. El vídeo completo permanece en el dispositivo. Por motor, Eri reutiliza hasta doce resultados en memoria con la huella de la imagen, durante dos minutos para escenas y cinco para personajes. |
| Buscar un resultado | Al pulsar **Buscar en Eri**, el título se consulta en las extensiones de vídeo habilitadas. Si los metadatos de Descubrir están activos, Eri puede consultar en AniList el nombre público de la obra devuelta por AnimeTrace para encontrar un título alternativo. |
| Visor de búsqueda por imagen | En Linux, abrir el visor conecta con la web pública de SauceNAO, Yandex o IQDB en una sesión temporal, separada de las cookies de reproducción. **Adjuntar captura** comparte un PNG con esa web y puede iniciar la búsqueda. **Usar selección** copia el texto marcado al campo del visor. Cada proveedor aplica su política de tratamiento. El navegador externo y el uso de una clave propia son opcionales. Eri conserva las claves de estas búsquedas solo mientras el diálogo está abierto. |
| Actualizaciones | Para comprobar versiones o descargar una actualización, una extensión o el catálogo sin conexión, Eri puede consultar GitHub y los repositorios configurados. |

La consulta de recomendaciones y la sincronización de tu cuenta son funciones independientes. Por ejemplo, desactivar las recomendaciones en línea no desconecta tu cuenta de AniList.

## Recuento opcional de instalaciones

En el resumen de la configuración inicial puedes activar **Ayudar a contar instalaciones**. La casilla empieza desmarcada. Si la activas, Eri guarda un código aleatorio compartido por los perfiles del equipo y envía a Supabase ese código, la plataforma y la versión inicial. El servidor guarda una huella del código, la fecha de recepción en UTC, la plataforma, la versión y si debe excluirse de las estadísticas. Conserva la huella para evitar duplicados. El recuento no incluye títulos, historial ni identificadores de hardware. Supabase recibe los datos habituales de conexión.

Si luego inicias sesión, Eri vuelve a enviar el código con tu sesión para excluir cuentas de prueba. La tabla de instalaciones no almacena tu cuenta. Eliminar los datos de la aplicación puede generar otro código si vuelves a participar. La opción no afecta al uso de Eri.

## Perfiles y sincronización entre dispositivos

El perfil original conserva su biblioteca. Los nuevos perfiles separan los favoritos, el historial, los ajustes y el avance en este equipo. Cualquier persona con acceso a la misma sesión del sistema puede seleccionar un perfil local. Las extensiones instaladas se comparten.

Al iniciar sesión en Eri con la sincronización activada se combinan automáticamente el perfil local y la biblioteca de tu cuenta. Eri cifra en el dispositivo el nombre y el color, los favoritos, el historial, las posiciones y los identificadores necesarios para reconocer series y episodios. La copia puede incluir direcciones de fichas, episodios y portadas. Se excluyen los vídeos descargados, los archivos de captura, las cookies y las credenciales de otras integraciones.

Supabase Vault guarda por separado la clave de recuperación de la biblioteca asociada a tu cuenta. El servidor puede recuperarla y entregarla a tu aplicación o al navegador cuando valida tu sesión. El navegador mantiene la clave y los registros abiertos en memoria. Cerrar sesión en la aplicación conserva tu perfil local. Utiliza un perfil diferente por cuenta.

Los perfiles sin cuenta pueden seguir utilizando códigos. Una copia antigua por código permanece separada y deja de recibir cambios al conectar el perfil a una cuenta. Para estas copias, Supabase conserva la copia cifrada, su versión, fechas, identificadores derivados y, en la versión con gestión de dispositivos, el nombre de cada equipo y su última conexión. El almacén seguro del sistema guarda el material de acceso local. Eri conserva la copia compartida hasta que se elimine. Al vincular un perfil se combinan los datos y las eliminaciones pueden propagarse a los demás dispositivos.

Quien reciba un **código de sincronización** válido puede vincular un dispositivo, leer, cambiar o borrar la copia. Los códigos nuevos de tipo ERI-P2 se usan una vez y se sustituyen al generar otro. Los códigos anteriores de tipo ERI-P1 siguen siendo reutilizables. Si copias un código, el sistema puede conservarlo en el portapapeles. Revocar un dispositivo corta sus futuras conexiones a esa biblioteca y deja intactos sus datos locales. Desvincular mantiene la copia remota. **Borrar copia de la nube** la elimina junto con los dispositivos y los contactos vinculados directamente a ella.

## Guardado automático y extensiones

Cuando inicias sesión, Eri guarda en Supabase tus preferencias de idioma, presentación, columnas, paleta de colores, acento, lectura, reproducción y seguimiento, el permiso de AnimeThemes y los servicios asociados. El catálogo puede mostrar los últimos doce informes de equipos. Cada uno contiene un identificador aleatorio, el sistema operativo, la fecha y los identificadores y versiones de extensiones que coinciden con el catálogo oficial de la aplicación. Las descargas, sus rutas y el código de tus fuentes locales quedan en tu dispositivo.

Los accesos de AniList y AnimeThemes y la clave personal de TMDB, si la usas, se cifran en reposo en Supabase Vault. Para TMDB mediante Eri se guarda la elección del servicio. Eri no guarda tu contraseña de AnimeThemes. El servidor puede descifrar estos accesos para restaurarlos en equipos que inicien sesión con tu cuenta. Este almacenamiento es independiente de la biblioteca cifrada en el dispositivo.

Puedes consultar y modificar los ajustes y desvincular servicios desde la web. Cerrar sesión detiene el intercambio en ese equipo y conserva los datos locales y la copia de la cuenta. Desvincular elimina el acceso guardado en la cuenta y se propaga a los equipos conectados. Para revocar el permiso original, usa también los controles del proveedor. Al eliminar el registro de autenticación de Eri se eliminan la biblioteca de la cuenta, su clave, los ajustes, informes y accesos asociados.

Vercel y GitHub Pages reciben la ruta del catálogo o del archivo solicitado y los datos de conexión. Si inicias sesión, el navegador guarda la sesión de Eri en el almacenamiento de la pestaña hasta que cierres sesión o termine la sesión de la pestaña. Al abrir la app, los enlaces de instalación llevan el identificador y la huella del paquete. Los de vinculación solo identifican el servicio.

## Cuenta social, amigos e invitaciones

Cuando están disponibles, **Entrar con Google** y **Entrar con Discord** abren el navegador para autorizar el acceso. El proveedor y Supabase Auth procesan los datos de identidad autorizados, que pueden incluir identificador, nombre, foto y correo electrónico. Eri usa el identificador de cuenta para recuperar el perfil social y conserva los datos de sesión en el almacén seguro. El proveedor no recibe la clave para descifrar la biblioteca. La conexión social es independiente de Discord Rich Presence.

Puedes activar un perfil social desde la barra superior o en **Ajustes → Cuentas vinculadas → Amigos y visibilidad**. Se asocia a tu cuenta o a tu biblioteca sincronizada. Supabase guarda el nombre y color que eliges, un código de amistad, las solicitudes, amistades e invitaciones y, si los añades, tu alias, avatar, portada, biografía y los títulos que destacas. La aplicación procesa las fotos en tu equipo y sube una copia recortada en PNG. Al cambiarla o elegir una imagen predeterminada se sustituye o elimina la copia anterior.

Una persona con perfil social que conozca o encuentre tu alias o código de amistad puede consultar tu ficha y enviarte una solicitud. Los enlaces y las solicitudes permiten identificar tu perfil. Elige con cuidado los datos que compartes. Tus contactos se muestran en las fichas ajenas solo si ambas partes activan **Mostrar mi red de amigos**. La visibilidad en línea se activa por separado, solo para amistades confirmadas. Si la habilitas, Supabase registra la hora de actividad y el estado caduca tras unos 100 segundos sin actualizarse.

Solo las amistades aceptadas pueden intercambiar mensajes directos. Supabase procesa y almacena el texto, los participantes, la hora y el estado de lectura para entregar los mensajes y contar los pendientes. Se usa HTTPS y el servicio puede leer el contenido. Los mensajes carecen de cifrado de extremo a extremo. Se conservan los últimos 100 de cada conversación y una tarea diaria retira los de más de 30 días. Al eliminar una amistad se borra la conversación de ambas partes junto con sus invitaciones mutuas. Los destinatarios pueden conservar copias por su cuenta.

Al recibir un enlace web externo en el chat, Eri muestra su dirección sin consultar ese sitio. Si pulsas **Vista previa**, tu equipo solicita la página y, cuando está disponible, una imagen que puede estar alojada en otro servidor. Esos servidores reciben tu dirección IP y la ruta solicitada con sus parámetros. Eri omite el fragmento que sigue a `#`, las cookies del perfil y la dirección de referencia. La miniatura permanece en memoria mientras se muestra la tarjeta. Al elegir **Abrir en el navegador** se aplican la sesión y los ajustes de tu navegador.

Al enviar una extensión JavaScript, Supabase guarda el archivo completo junto con el mensaje, con los mismos plazos de conservación y borrado. Tu contacto puede descargarlo y conservar una copia. Eri no adjunta ajustes, cookies ni cuentas. Cualquier secreto escrito dentro del código se comparte con el archivo. Revisa el contenido antes de enviarlo. La aprobación de un archivo se guarda como una huella local. Las fuentes de plantilla genérica comparten el nombre, la dirección HTTPS pública y la huella del lector. El lector consulta el sitio al pulsar **Instalar**.

Las invitaciones entre amigos contienen el acceso de invitado a una sala. Se muestran hasta diez minutos o hasta el cierre de la sala y se retiran periódicamente. El código de amistad es distinto del código privado de sincronización. **Eliminar perfil social** borra la ficha, sus imágenes, solicitudes, amistades, invitaciones y mensajes. **Cerrar sesión** desconecta la cuenta en ese dispositivo. Para solicitar la eliminación del registro de autenticación en Supabase, utiliza el contacto de esta página. Nunca envíes contraseñas ni códigos privados por correo.

Al publicar en Comunidad, las demás personas con perfil social pueden leer tu texto y apodo y ver la imagen que adjuntes. Supabase guarda la autoría, el contenido, el hilo, la fecha y los reportes. Las publicaciones y los comentarios se conservan hasta su retirada. Al eliminarlos o borrar tu perfil se quitan la autoría, el texto y la imagen de tus aportaciones. Puede quedar un marcador que mantiene juntas las respuestas ajenas. Los reportes vinculan a quien informa con el contenido para ocultarlo y permitir su revisión.

Cada valoración se vincula al perfil y al título para que puedas cambiarla o retirarla. La comunidad ve la media, el número de votos, las tendencias y las recomendaciones generales. Tu voto se borra si lo retiras o eliminas el perfil.

## Catálogo web y enlaces

Los enlaces a títulos y episodios exponen el nombre y el identificador del anime y, cuando corresponde, el número del capítulo. Los enlaces a publicaciones contienen el número de la publicación. La página de enlace no descarga el debate. El contenido se consulta al abrir Eri con un perfil social.

Vercel aloja la web de Eri y recibe los datos de conexión y la ruta solicitada, incluido el alias o código de amistad en las páginas de perfil. Los servicios donde compartas el enlace pueden leer esa dirección y generar una vista previa. La página de perfil prepara la vista previa con el alias y una ilustración de Eri. La aplicación de escritorio consulta la ficha tras identificarte.

El navegador consulta a AniList para cargar portadas, fichas, búsquedas, filtros, títulos guardados y listas públicas. Al consultar una lista se envía el nombre de usuario que escribes. La apariencia se guarda en el almacenamiento local del navegador. Sin sesión, **Guardados** conserva los identificadores en este navegador. Al iniciar sesión se incorporan a tu biblioteca y se retiran de la lista local cuando se confirma el guardado. Si eliges abrir Eri, el sistema entrega el enlace de perfil, sala o anime a la aplicación instalada. El navegador o el sistema pueden conservar el enlace en su historial.

## Salas de Watch Party

Cada participante obtiene el vídeo desde su propia fuente. La sala intercambia un identificador de episodio, el estado del reproductor, la posición, la duración, la velocidad y datos técnicos para mantener la sincronía. El progreso individual se guarda en el perfil de cada participante. Si eliges mostrar tu perfil, los participantes de la sala verán tu nombre y color. Cualquier persona con la invitación válida puede entrar mientras haya cupo.

Al unirte en escritorio, Eri puede abrir automáticamente la ficha y el episodio que elija el anfitrión. Las personas que se unen conocen esa selección. En salas por Internet, Supabase mantiene temporalmente la pertenencia a la sala, el último estado, la selección cifrada y las confirmaciones de que los equipos están listos. La clave para la selección se deriva del secreto de la sala. La sala caduca tras unos 70 segundos sin actividad del anfitrión o al alcanzar seis horas y se limpia periódicamente. Vercel aloja la página de invitación. Al abrirla, recibe la solicitud web y su dirección IP. El código de sala va en el fragmento del enlace y la web lo retira de la barra de direcciones al leerlo. En red local, los participantes se conectan al dispositivo anfitrión. Si usas un servidor propio, su operador gestiona la conexión. Si compartes un enlace por Discord u otra aplicación, ese servicio y los destinatarios tendrán acceso al mensaje.

Si eliges compartir el acceso a una sala de Internet en Discord, Eri crea un enlace temporal. En una sala pública, cualquier persona con ese enlace puede solicitar la entrada automática. En una sala con aprobación, el visitante elige un nombre. Este nombre no acredita su identidad de Discord. El nombre y la respuesta del anfitrión viajan cifrados entre los dos equipos por Supabase Realtime. El servicio procesa datos de conexión, identificadores temporales y mensajes cifrados. Tras la aceptación, el invitado recibe la invitación privada de la sala. Ocultar el enlace impide nuevas entradas mediante ese enlace. Para retirar el acceso a quienes ya recibieron la invitación, finaliza la sala.

## Qué comparte Discord Rich Presence

Esta opción está **apagada de inicio** en Linux y Windows. Si la activas, el reproductor integrado se comunica con la aplicación de escritorio de Discord en el mismo equipo. Otras personas pueden ver la actividad según la configuración de tu cuenta de Discord.

En el panel del reproductor de escritorio o en **Ajustes → Cuentas vinculadas → Actividad en Discord** puedes elegir qué compartir.

- **Mostrar actividad en Discord** permite comunicar si estás reproduciendo o has pausado un episodio. La conexión usa el identificador público de la aplicación y el identificador del proceso local.
- **Mostrar título, episodio y progreso** incluye el título, el episodio, la temporada cuando se conoce y los tiempos de reproducción cuando están disponibles. Si desactivas esta opción, se omiten también las portadas y los botones. Aún puede verse que estás viendo o has pausado un episodio.
- **Mostrar portada** permite enviar a Discord la dirección pública de una imagen de catálogo admitida. Discord puede solicitar esa imagen al proveedor.
- **Mostrar botones en Discord** permite compartir enlaces a la ficha o episodio, una búsqueda por título, la instalación de Eri y, si lo eliges como anfitrión, el acceso temporal a la sala. Los enlaces de catálogo pueden incluir el título, el identificador de AniList y el número de episodio. El código privado queda fuera de la actividad. La vista previa en Ajustes usa datos ficticios.
- **Incluir episodios descargados** permite compartir su reproducción. Se excluyen de inicio y se muestran sin portada. Eri omite las rutas de los archivos y las direcciones de reproducción en la actividad.

La instalación personal de **Eri en Discord** solicita el permiso de comandos. Al usar `/eri` o el autocompletado, Discord envía la interacción a la función de Eri en Vercel. Esta recibe los datos de la interacción, incluidos los identificadores que adjunte Discord y las opciones introducidas. Cuando buscas anime, consulta AniList con el texto o el identificador de la serie. El código conserva temporalmente en memoria resultados públicos de catálogo por identificador durante un máximo de cinco minutos. Para obtener la sinopsis en español, Eri puede consultar TMDB con el título original del catálogo, el tipo de obra y el año. Discord puede descargar las imágenes públicas de la ficha. Las respuestas se dirigen a quien usó el comando. Pega las invitaciones privadas solo en la aplicación Eri.

Si ejecutas `/eri sala` dentro de un servidor, Eri usa el identificador proporcionado por Discord para consultar a los anfitriones que eligieron ese servidor. La consulta usa Supabase Realtime. Puede devolver título, episodio, ocupación, modo de acceso y un enlace temporal. Eri no lee el chat del servidor ni mantiene un historial de las salas consultadas. Otras personas pueden reenviar el enlace mientras siga activo.

**Vincular servidor** ofrece un enlace personal de diez minutos. La página retira el fragmento de la dirección e intenta abrir Eri. Al confirmar, la aplicación canjea el enlace en Vercel y conserva en el llavero del perfil local la autorización, los cuatro últimos dígitos del servidor y el nombre opcional que escribas. Puedes sustituir el vínculo o elegir **Desvincular servidor** en los ajustes de Discord de Eri. La elección se limita a ese perfil en el equipo. Las salas ocultas o llenas quedan fuera del listado.

Al conectar, la biblioteca de comunicación puede recibir en memoria el identificador, nombre de usuario, nombre visible, referencia al avatar y atributos de la cuenta de Discord. La integración de Eri no guarda esos datos en el historial ni los usa para recomendaciones. Conserva en el dispositivo el identificador público de la aplicación y tus preferencias de publicación.

Al desactivar la función, cerrar el reproductor o finalizar el episodio, Eri solicita a Discord que retire la actividad si hay conexión. Esto no borra los datos que Discord ya haya procesado ni las copias que otras personas hayan visto o guardado. Consulta la [Política de Privacidad de Discord](https://discord.com/privacy) para conocer sus controles y plazos.

## Cómo gestionar o eliminar tus datos

1. Revisa los permisos de catálogo, avances, música y seguimiento en **Ajustes**. Usa **Restablecer recomendaciones** para eliminar preferencias aprendidas y **Descargas** para retirar archivos que ya no quieras conservar.
2. Revisa por separado el historial, la biblioteca y los archivos exportados. Antes de eliminar los datos locales de la aplicación desde el sistema, guarda lo que quieras conservar. El borrado local puede ser irreversible.
3. Desconecta las cuentas que ya no uses. Para eliminar datos sincronizados, revocar permisos o ejercer tus derechos ante un proveedor, consulta también los controles de ese servicio.
4. Para solicitar información, corrección o eliminación de datos que pueda tener el proyecto, utiliza el contacto privado que figura a continuación. Indica la función afectada y qué necesitas. Evita incluir contraseñas, credenciales, historiales completos o archivos de vídeo.

## Contacto y cambios

Para consultas sobre Eri o solicitudes de acceso, corrección o eliminación de datos, utiliza el [correo de contacto publicado en el sitio oficial de Eri](https://skcontreras.github.io/eri/privacidad/#contacto-y-cambios).

Si escribes, el proyecto recibe tu dirección y lo que incluyas en el mensaje para atender tu consulta. Los [informes en GitHub](https://github.com/SkContreras/eri/issues) son públicos. Utiliza el correo para solicitudes que incluyan datos personales.

Las revisiones de esta política se identificarán por su fecha en el repositorio. Podrás consultar el historial de cambios antes de activar nuevas funciones.
