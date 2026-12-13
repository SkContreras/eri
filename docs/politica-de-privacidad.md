# Política de Privacidad de Eri

> **Borrador para revisión · 12 de diciembre de 2026**
> Esta propuesta aún no está en vigor. Algunas funciones descritas están en desarrollo.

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
