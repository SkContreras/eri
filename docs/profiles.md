# Perfiles y sincronización de Eri

La biblioteca que ya tenías sigue en el perfil original. Puedes usar Eri sin conexión y sin activar la sincronización.

## Con tu cuenta de Eri

En las versiones con sincronización automática basta con iniciar sesión en **Ajustes → Cuentas vinculadas**. La misma cuenta abre tu biblioteca en otros equipos y en [Mis listas](https://eri-watch-party.vercel.app/listas). Tu perfil, favoritos, historial y progreso se combinan con los datos locales. Las descargas y las rutas de tus archivos quedan en el equipo. [Consulta los ajustes y los servicios vinculados](cuentas-vinculadas.md).

La app agrupa cambios durante dos segundos. Mientras está en primer plano comprueba si hay novedades cada 45 segundos y al recuperar el foco. Cerrar sesión mantiene la biblioteca en el perfil local y detiene el intercambio. Para evitar mezclar datos, usa un perfil distinto para cada cuenta.

Si utilizabas códigos, inicia sesión en el equipo donde tienes tu biblioteca más completa. Eri incorpora los datos de ese perfil a la cuenta y deja de actualizar la copia anterior por código. Esta copia sigue existiendo y sus códigos solo abren esa biblioteca anterior. No se puede recuperar con Google o Discord una copia que nunca se haya incorporado a la cuenta.

La aplicación y la web cifran la biblioteca con AES-256-GCM. Supabase Vault guarda el secreto de recuperación. El servidor puede recuperarlo y lo entrega al titular tras validar su sesión. Los límites por copia son 2 MiB de texto cifrado y 24 MiB antes de comprimir. El cliente conserva sus cambios locales si falla la conexión y los vuelve a intentar.

## Usar más de un perfil

En **Ajustes → Perfiles**, elige **Editar** para cambiar tu nombre y el color del avatar o **Nuevo perfil** para crear una biblioteca vacía. Con varios perfiles, cierra y vuelve a abrir Eri para elegir uno antes de que se carguen las bases de datos. Los perfiles locales comparten la instalación y las extensiones. Quien use la misma sesión del sistema puede abrir cualquiera de ellos. El selector no pide PIN.

## Opción anterior para perfiles sin cuenta

1. En el primer dispositivo, abre **Ajustes → Perfiles → Activar sincronización** y confirma el envío de la biblioteca cifrada.
2. Pulsa **Ver código**. Los perfiles nuevos generan un código privado de un solo uso (`ERI-P2`). Al generar otro, el anterior queda invalidado. **Quien use el código puede leer, cambiar o borrar la copia en la nube.** No lo uses como código de amistad. Si lo copias, ten en cuenta el historial del portapapeles.
3. En el segundo dispositivo, selecciona el perfil local de destino. Si prefieres mantener separada una biblioteca que ya existe, crea un perfil vacío y vuelve a abrir la aplicación.
4. Elige **Vincular con código**, introduce el código y confirma la combinación. Eri adopta el nombre y color de la nube y combina las bibliotecas. Si un título necesita una extensión, tendrás que tenerla disponible en ambos dispositivos.
5. Eri comprueba automáticamente el perfil vinculado al iniciar y al regresar del segundo plano. En primer plano agrupa los cambios durante 30 segundos y consulta la versión cada cinco minutos cuando no hay cambios. Si falla la conexión, conserva las ediciones locales y vuelve a intentarlo. También puedes pulsar **Reintentar**. Si el sistema no permite acceder al almacén seguro, la sincronización se pausa.

### Gestionar los equipos

En **Dispositivos → Ver dispositivos**, puedes renombrar la conexión actual o revocar el acceso de otro equipo. La revocación impide futuras consultas y cambios desde ese equipo e invalida el código pendiente. Conserva las copias locales y las descargas. Se admiten hasta doce dispositivos por perfil nuevo.

**Desvincular** quita la conexión actual. Antes de retirar el último equipo, genera un código y guárdalo de forma segura. Sin dispositivos ni un código válido, Eri no puede recuperar la biblioteca cifrada. **Borrar copia de la nube** comprueba la versión y, tras confirmación, elimina la copia remota y el perfil social asociado a esa biblioteca. Conserva las bibliotecas locales y cualquier cuenta social independiente.

Los perfiles anteriores (`ERI-P1`) mantienen su código reutilizable. Para utilizar la gestión de equipos con uno de ellos, sincroniza primero todos los cambios y conserva una copia local completa. Después puedes borrar la copia antigua de la nube y volver a activar la sincronización. Cada equipo adicional necesitará un código nuevo.

## Datos y límites de las copias por código

- Se incluyen el nombre y color, favoritos, historial, avance por episodio e identificadores de catálogo necesarios, como fuente, páginas de fichas y episodios y portadas web compatibles. Se filtran rutas de portada locales, enlaces de vídeo y parámetros sensibles conocidos. Se excluyen archivos descargados, capturas, ajustes, cookies y credenciales de otras integraciones.
- La aplicación cifra el contenido con AES-256-GCM antes de enviarlo. Del código aleatorio de 256 bits se derivan claves distintas de cifrado y acceso mediante HKDF-SHA256. El dispositivo guarda el material de cifrado y su credencial en el almacén seguro del sistema. La función de Supabase recibe el identificador de acceso derivado por HTTPS. PostgreSQL conserva su hash, la versión, la fecha de cambio y los datos cifrados. El proveedor puede procesar metadatos de conexión como la IP y el momento de la petición. Las bases de datos locales de Eri conservan su formato habitual.
- Los dispositivos comparan su última copia cifrada, el estado local y la nube. Una biblioteca nueva vacía no borra la anterior. Las eliminaciones se propagan mediante marcas. Si dos clientes cambian la misma entrada, se compara la fecha de cada cambio y en empate se prioriza el borrado. Conviene mantener la hora del sistema actualizada. Un cambio de versión simultáneo obliga a recalcular la combinación. Si se modifica el avance durante la descarga, se conserva el cambio local para la siguiente sincronización.
- El piloto admite 128 perfiles sincronizados en total, con 2 MiB por copia cifrada en base64 y 24 MiB antes de comprimir. Si se alcanza un límite, se conserva la biblioteca local. Los perfiles exclusivamente locales no ocupan cupo.
- El código da acceso a un único perfil. La cuenta de [Comunidad](community.md) no permite recuperar la clave de una copia antigua por código.

## Desarrollo y verificación

Para las bibliotecas nuevas, sigue también la [configuración del servicio de comunidad](community.md#instalación-del-servicio). La función original se conserva para clientes anteriores.

El proyecto gratuito de Eri usa un esquema privado `eri_profiles` y una función `profiles` independientes de Watch Party. Para una instancia propia, aplica una vez [schema.sql](../tools/profiles/schema.sql) y publica [profiles.ts](../tools/profiles/profiles.ts) como punto de entrada de la función `profiles`. La función verifica la clave publicable del proyecto y la credencial derivada de cada perfil, sin JWT de usuario. Requiere las variables integradas `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEYS` y `SUPABASE_SECRET_KEYS`. Solo el servicio puede ejecutar la operación SQL. Configura el cliente de otra instancia con `--dart-define=ERI_SYNC_PROJECT=...` y `--dart-define=ERI_SYNC_PUBLIC_KEY=...`. Nunca incluyas una clave privada del servidor en el cliente.

```sh
flutter pub get
flutter test test/profile_sync_test.dart test/profile_storage_test.dart test/profile_settings_test.dart
node --test tools/profiles/profiles_test.mjs
```

La prueba con Isar usa el binario incluido para Linux x86-64. Las pruebas de validación del servicio usan Node 24. Para comprobar explícitamente la función remota, `dart run tools/profiles/check_online.dart` crea una copia temporal con datos ficticios, comprueba el aislamiento, la concurrencia y el borrado, y la elimina al finalizar. Las pruebas automáticas ordinarias no acceden a la nube.
