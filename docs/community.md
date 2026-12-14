# Comunidad en Eri

## Añadir a alguien e invitarlo a ver un episodio

1. En **Ajustes → Comunidad**, usa una [biblioteca sincronizada con gestión de dispositivos](profiles.md) o inicia sesión en el navegador con un proveedor habilitado. Cada identidad social conserva sus propias amistades. Iniciar sesión no descarga la biblioteca ni recupera su clave.
2. Pulsa **Activar perfil social**. Eri comparte el nombre y color del perfil con quienes reciban tu solicitud. Para cambiar esos datos, edita tu perfil en Ajustes y pulsa **Actualizar nombre y color** en Comunidad.
3. Comparte únicamente el **código de amistad de 12 caracteres**. La otra persona pulsa **Añadir amigo** y envía la solicitud. Puedes aceptarla o rechazarla. El código de sincronización que empieza por `ERI-P` es privado.
4. Si quieres que tus amigos sepan cuándo estás usando Eri, activa **Mostrarme en línea**. La opción está desactivada al principio. Solo tus amistades confirmadas ven el estado. La marca de actividad caduca a los 100 segundos sin actualización. La lista se actualiza en primer plano cada minuto si estás visible y cada tres minutos en otro caso. Puedes pulsar **Actualizar** para verla antes.
5. Como anfitrión, crea una [Watch Party](watch-party.md) por Internet y pulsa **Invitar** junto al nombre de tu amigo. El invitado abre el mismo episodio y elige la invitación en el reproductor. La invitación dura como máximo diez minutos y deja de funcionar cuando termina la sala. El nombre y el color dentro de la sala se comparten por separado mediante **Mostrar mi perfil en la sala**.

Al eliminar una amistad, Eri retira las invitaciones mutuas. **Eliminar perfil social** borra la ficha, solicitudes, amistades e invitaciones. Puedes cerrar la sesión del proveedor por separado. Las cuentas externas y la biblioteca se conservan. Consulta la [política de privacidad](https://skcontreras.github.io/eri/privacidad/).

## Instalación del servicio

1. En Supabase aplica una sola vez el [esquema de perfiles](../tools/profiles/schema.sql), el [esquema de salas](../tools/watch_party/supabase/schema.sql) y la [lista de participantes](../tools/watch_party/supabase/roster.sql). Omite lo que ya esté instalado.
2. Aplica [devices.sql](../tools/community/devices.sql) y después [social.sql](../tools/community/social.sql). Este último incluye la limpieza periódica de invitaciones. Las bibliotecas nuevas usan una credencial por equipo y un identificador distinto del formato anterior.
3. Mantén las funciones `profiles` y `party` descritas en sus respectivas guías. Despliega [hub.ts](../tools/community/hub.ts) como `hub` sin verificación JWT en la puerta de enlace. La función valida la clave publicable del proyecto y comprueba la identidad en Supabase Auth o la credencial de dispositivo en la operación SQL. El acceso social por OAuth no autoriza operaciones de biblioteca. Usa los valores de servidor integrados de Supabase. No empaquetes secretos en el cliente.
4. En cada proveedor web, registra la URL de retorno que aparece en Supabase Auth, con la forma `https://<proyecto>.supabase.co/auth/v1/callback`. Guarda el ID y el secreto solo en la configuración de ese proveedor en Supabase. Añade `http://127.0.0.1:49327/eri/auth` a las redirecciones permitidas en Supabase. El cliente usa PKCE y escucha en la interfaz local mientras espera el retorno. La sesión se guarda por perfil en el almacén seguro del sistema. El acceso de Discord es independiente de Rich Presence.
5. Para una instalación propia, configura las variables de compilación de [perfiles](profiles.md) y [salas](watch-party.md) con el mismo proyecto de Supabase.

## Pruebas

```sh
flutter test test/community_integration_test.dart test/watch_party_dialog_test.dart
node --test tools/community/test_hub.mjs tools/watch_party/test*.mjs tools/profiles/profiles_test.mjs
flutter test --no-pub --reporter expanded tools/community/measure.dart
```

En una base de pruebas ejecuta [test.sql](../tools/community/test.sql) entre `BEGIN` y `ROLLBACK`. Para validar un despliegue, `dart run tools/community/check_online.dart` crea dos bibliotecas de prueba, verifica el enlace de un solo uso, el descifrado, la revocación y las invitaciones entre usuarios ficticios. Al terminar cierra la sala y elimina las bibliotecas. No contacta a usuarios reales.

### Medición local de los servicios en Linux

Se descartó una pasada de calentamiento. Se alternaron tres pasadas de seis segundos por caso en el mismo proceso de pruebas de Flutter. Las cifras son medianas.

| Caso | CPU de un núcleo | Pico de memoria residente | Datos WebSocket por invitado |
| --- | ---: | ---: | ---: |
| Watch Party local | 2,03 % | 306,37 MiB | 481 B |
| Sala con avatar, Discord simulado y biblioteca | 2,32 % | 304,34 MiB | 493 B |

El segundo caso cifró y descifró 100 entradas sintéticas una vez por pasada. Se generaron 876 bytes de texto cifrado en memoria y una actualización de actividad para el cliente simulado de Discord. El recuento de WebSocket incluye el ingreso y los mensajes en ambos sentidos, sin cabeceras de transporte. El proceso reutiliza memoria entre pasadas, por lo que la diferencia de memoria no permite deducir un ahorro. La prueba excluye la decodificación de vídeo y el tráfico hacia servicios externos.
