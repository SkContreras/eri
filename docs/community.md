# Comunidad en Eri

## Entrar y personalizar tu perfil

En la bienvenida de escritorio pulsa **Continuar con Google** para entrar o registrarte. Confirma en tu navegador y vuelve a Eri. Si prefieres empezar por el catálogo, elige **Explorar sin cuenta**. Puedes volver a entrar desde el avatar de la barra superior. También puedes activar Comunidad desde una [biblioteca sincronizada con gestión de dispositivos](profiles.md). Cada identidad mantiene sus propias amistades.

1. Elige tu nombre visible al crear el perfil. Eri conserva el nombre de una cuenta existente. El acceso con Google y la vinculación de tu biblioteca se gestionan por separado.
2. Abre **Mi perfil → Editar perfil**. Elige una de seis imágenes de avatar y tres portadas o pulsa **Subir foto**. La app recorta en el dispositivo imágenes de hasta 12 MiB, con un límite de 40 megapíxeles. Para un buen resultado usa un cuadrado para el avatar y un formato de 3 a 1 para la portada.
3. Escribe tu biografía de hasta 200 caracteres. Destaca hasta ocho animes escritos a mano o seleccionados entre las sugerencias de tu biblioteca. Solo los títulos que guardes aquí se incorporan a tu perfil social.
4. En **Alias para compartir** elige de 3 a 24 letras latinas sin acentos, números o guiones bajos. Empieza con una letra o número. Eri usa minúsculas y reserva los códigos de 12 dígitos hexadecimales. Guarda los cambios y pulsa **Copiar enlace**. Si cambias tu alias, comparte el enlace nuevo.
5. Al activar **Mostrar mi red de amigos**, otras personas pueden descubrir las amistades que también hayan activado esa opción. Puedes desactivarla cuando quieras. Tu propia lista de contactos sigue accesible en **Amigos**.

## Contactos, mensajes e invitaciones

| Acceso en la barra | Cómo usarlo |
| --- | --- |
| Amigos y solicitudes | Abre el enlace del perfil o escribe su alias en la búsqueda. Revisa el perfil antes de pulsar **Enviar solicitud**. También sirven los códigos de amistad anteriores. |
| Notificaciones | Revisa solicitudes, aceptaciones, mensajes nuevos e invitaciones. Puedes aceptar o descartar cada solicitud recibida. |
| Mensajes | Elige una amistad confirmada para conversar. Los mensajes son de texto y tienen un máximo de 1.000 caracteres. El servicio conserva los últimos 100 de cada conversación y retira a diario los de más de 30 días. |
| Unirse a sala | Abre una invitación de Internet o entra desde el aviso de un amigo. Consulta [Watch Party](watch-party.md) para crear y gestionar la sesión. |

El [sitio de Eri](https://eri-watch-party.vercel.app/amigos) abre el perfil o tus solicitudes en la aplicación instalada. Los enlaces de perfil incluyen el alias o el código de amistad. **Guarda en privado los códigos de sincronización que empiezan por ERI-P**. Quien tenga un código válido puede acceder a la biblioteca.

En **Ajustes → Comunidad** puedes activar **Mostrarme en línea**. Solo tus amistades confirmadas verán ese estado. Caduca tras unos 100 segundos sin actualización. En primer plano la barra comprueba los cambios aproximadamente cada 25 segundos. Una conversación abierta se actualiza cada cuatro segundos mientras hay conexión.

Las invitaciones entre amigos duran hasta diez minutos y caducan al cerrar la sala. **Eliminar amistad** retira las invitaciones mutuas y borra la conversación de ambos. **Eliminar perfil social** borra tu ficha, imágenes, solicitudes, amistades, invitaciones y conversaciones. Puedes cerrar la sesión del proveedor por separado. Tu biblioteca se conserva. Lee la [política de privacidad](https://skcontreras.github.io/eri/privacidad/) antes de compartir información personal.

## Personalizar la reproducción y Discord

En los controles del reproductor nativo de escritorio abre el panel de ajustes. Elige **Ajustar**, **Recortar** o **Estirar**, atenúa la imagen hasta un 60 % y decide si se ocultan los controles a los 2, 3, 5 u 8 segundos. Puedes ajustar el tamaño y el fondo de los subtítulos de texto. Algunas pistas integran su propio diseño. Estos ajustes son locales.

Para mostrar lo que ves, abre Discord de escritorio y activa **Compartir actividad en Discord** en ese panel. Puedes elegir si compartes el título, la temporada y el episodio disponibles, el progreso, la portada y la reproducción de descargas. El panel muestra el estado del envío local. La visibilidad final depende de Discord. Puedes revisar las mismas opciones en **Ajustes → Siguiendo → Discord Rich Presence**. La aplicación usa el identificador público de Eri y busca Discord instalado de forma nativa, con Flatpak o con Snap en Linux. La conexión a Comunidad es independiente.

## Instalación del servicio

1. En Supabase aplica una sola vez el [esquema de perfiles](../tools/profiles/schema.sql), el [esquema de salas](../tools/watch_party/supabase/schema.sql) y la [lista de participantes](../tools/watch_party/supabase/roster.sql). Omite lo que ya esté instalado.
2. Aplica [devices.sql](../tools/community/devices.sql) y después [social.sql](../tools/community/social.sql). Este último incluye la limpieza periódica de invitaciones. Las bibliotecas nuevas usan una credencial por equipo y un identificador distinto del formato anterior.
3. Aplica en orden las migraciones de [perfiles y mensajes](../supabase/migrations/20261214042124_eri_community_profiles_and_chat.sql) y [navegación de salas](../supabase/migrations/20261214042125_eri_shared_navigation.sql). Continúa con [consistencia de Comunidad](../supabase/migrations/20261214090000_community_consistency.sql) y [espera de participantes](../supabase/migrations/20261214090100_party_readiness.sql). En una instalación con las dos primeras migraciones solo se aplican las dos últimas.
4. Mantén las funciones `profiles` y `party` descritas en sus respectivas guías. Despliega [hub.ts](../tools/community/hub.ts) como `hub` sin verificación JWT en la puerta de enlace. La función valida la clave publicable del proyecto y comprueba la identidad en Supabase Auth o la credencial de dispositivo en la operación SQL. El acceso social por OAuth no autoriza operaciones de biblioteca. Usa los valores de servidor integrados de Supabase. No empaquetes secretos en el cliente.
5. En cada proveedor web, registra la URL de retorno que aparece en Supabase Auth, con la forma `https://<proyecto>.supabase.co/auth/v1/callback`. Guarda el ID y el secreto solo en la configuración de ese proveedor en Supabase. Añade `http://127.0.0.1:49327/eri/auth` a las redirecciones permitidas en Supabase. El cliente usa PKCE y escucha en la interfaz local mientras espera el retorno. La sesión se guarda por perfil en el almacén seguro del sistema. El acceso de Discord es independiente de Rich Presence.
6. Para una instalación propia, configura las variables de compilación de [perfiles](profiles.md) y [salas](watch-party.md) con el mismo proyecto de Supabase.

Actualiza las funciones `hub` y `party` tras las migraciones y antes de distribuir el cliente. Las versiones previas necesitan actualizarse para editar un perfil, eliminar un contacto o descartar una invitación. Estas operaciones requieren ahora la revisión del perfil, el estado del vínculo o la sala concreta. Los mensajes de versiones anteriores se aceptan sin garantía de deduplicación. Solo los clientes nuevos confirman la lectura de los mensajes que llegaron a pantalla.

Las descargas anteriores que carecen de clasificación de origen quedan excluidas de la actividad de Discord, incluso si se habilitó compartir descargas.

## Pruebas

```sh
flutter test test/community_integration_test.dart test/community_links_test.dart test/community_ui_test.dart test/community_chat_test.dart
flutter test test/viewer_panel_test.dart test/discord_playback_test.dart test/discord_ipc_test.dart
node --test test/watch_party_postgres.test.cjs
node --test tools/community/test_hub.mjs tools/watch_party/test_invite.mjs tools/watch_party/test_party_api.mjs tools/profiles/profiles_test.mjs
flutter test --no-pub --reporter expanded tools/community/measure.dart
```

La prueba de PostgreSQL crea un clúster desechable sin escucha TCP. Usa `pg_config` o la variable `ERI_TEST_PG_BIN` para localizar los ejecutables. Incluye [test.sql](../tools/community/test.sql) y [test_v2.sql](../tools/community/test_v2.sql). Para validar un despliegue, `dart run tools/community/check_online.dart` crea dos bibliotecas de prueba, verifica el enlace de un solo uso, el descifrado, la revocación, las fotos opcionales, los alias, la privacidad, los mensajes y las invitaciones entre usuarios ficticios. Al terminar cierra la sala y elimina las bibliotecas. No contacta a usuarios reales.

### Medición local de los servicios en Linux

Se descartó una pasada de calentamiento. Se alternaron tres pasadas de seis segundos por caso en el mismo proceso de pruebas de Flutter. Las cifras son medianas.

| Caso | CPU de un núcleo | Pico de memoria residente | Datos WebSocket por invitado |
| --- | ---: | ---: | ---: |
| Watch Party local | 2,03 % | 306,37 MiB | 481 B |
| Sala con avatar, Discord simulado y biblioteca | 2,32 % | 304,34 MiB | 493 B |

El segundo caso cifró y descifró 100 entradas sintéticas una vez por pasada. Se generaron 876 bytes de texto cifrado en memoria y una actualización de actividad para el cliente simulado de Discord. El recuento de WebSocket incluye el ingreso y los mensajes en ambos sentidos, sin cabeceras de transporte. El proceso reutiliza memoria entre pasadas, por lo que la diferencia de memoria no permite deducir un ahorro. La prueba excluye la decodificación de vídeo y el tráfico hacia servicios externos.
