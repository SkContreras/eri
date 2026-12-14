# Watch Party en Eri

Dos o más personas pueden ver juntas una serie desde el reproductor nativo. Cada una necesita acceso al episodio en su dispositivo. La sala admite un anfitrión y hasta diez invitados.

## Internet con Vercel y Supabase

En esta versión, entra en **Watch Party → Internet → Crear sala**. Comparte la invitación en privado. En el otro dispositivo abre el mismo episodio y pega el enlace completo, el mensaje de Discord o el código que empieza por `ERI2.` en **Unirme**. El enlace muestra una guía de acceso y un botón para copiar el código.

El panel indica cuántas personas hay de 11 plazas y muestra el tipo de conexión. El código está oculto al abrir el panel. **Mostrar código** permite revisarlo. En **Unirme**, usa **Pegar invitación** para leer el portapapeles y comprueba el destino antes de pulsar **Unirme a la sala**.

La página estática lee el código en el fragmento del enlace y lo elimina de la barra de direcciones. El código no forma parte de la petición HTTP a Vercel. El destinatario y la aplicación de mensajería elegida sí reciben el enlace. Cualquier persona que conozca ese código puede solicitar acceso mientras haya plazas.

Los clientes usan identificadores aleatorios por sesión. **Mostrar mi perfil en la sala** permite compartir el nombre y el color del avatar con los demás participantes. De forma predeterminada entras sin mostrar el perfil. En una sala de Internet, puedes [invitar a tus amigos](community.md) desde el reproductor.

Durante la sesión, Eri registra el avance de cada persona en su propio perfil al pausar y a intervalos de unos 30 segundos mientras avanza la reproducción. Si ese perfil tiene activada la sincronización, los cambios se incorporan a su biblioteca cifrada.

La función de Supabase valida el código de sala y la credencial temporal de cada participante. El servidor almacena sus huellas, el último estado, el identificador derivado del episodio y el tiempo de vigencia. Supabase recibe las direcciones de red al procesar las conexiones. La página de Vercel no recibe estados de reproducción.

El anfitrión publica la posición y los cambios de reproducción directamente en un canal privado de Supabase Realtime. Los invitados escuchan. Eri confirma el acceso al entrar, conserva una copia del estado para la reconexión y comprueba el desfase localmente. Renueva la sesión aproximadamente cada 30 segundos si el canal está conectado y, si hay invitados, transmite una referencia cada 10 segundos. Si se interrumpe Realtime, durante la reconexión consulta el estado cada cuatro segundos. Las salas expiran tras 70 segundos sin contacto del anfitrión o al alcanzar seis horas. La limpieza se ejecuta cada minuto. El servicio gestionado limita las salas activas a 16 con un máximo de diez invitados por sala. El servidor propio tiene límites independientes.

### Estabilidad de la reproducción

Las acciones de reproducción y pausa tienen prioridad. Al arrastrar el control de posición se agrupan los cambios y se conserva la posición final. Eri guarda una copia para la reconexión con un intervalo mínimo de 750 ms entre escrituras consecutivas de posición cuando se usa Realtime. El canal sigue llevando las órdenes mientras se actualiza esa copia.

El invitado estima el tiempo de tránsito con la mitad del viaje de ida y vuelta de cada extremo. Al reanudar, el anfitrión envía una muestra adicional tras 800 ms. Si los dos están reproduciendo y la diferencia es de 90 a 450 ms, el invitado puede acelerar o frenar un 4 % (5 % si supera 200 ms) durante un máximo de 6,5 segundos por ajuste. Las correcciones afectan al decodificador y conservan la preferencia de velocidad. Las diferencias mayores de 450 ms en reproducción o 120 ms en pausa se corrigen mediante un salto. Al reanudar, Eri mide la diferencia cuando el reproductor empieza a avanzar y evita volver a buscar el fotograma por retrasos pequeños.

Si falla una petición HTTP con el canal activo, Eri reintenta la petición antes de interrumpir la reproducción. Si se corta el canal, mantiene la copia HTTPS y vuelve a suscribirse con espera progresiva. Cuando se pierde toda la conexión, el invitado se pausa y la sesión intenta volver con la misma plaza. **Reintentar ahora** acorta la espera. Una sala caducada requiere una invitación nueva.

### Configurar otra instalación

1. En un proyecto Supabase dedicado aplica una vez [el esquema](../tools/watch_party/supabase/schema.sql), incluida la tarea de limpieza. Aplica después [roster.sql](../tools/watch_party/supabase/roster.sql) para habilitar los nombres y colores opcionales. La función SQL solo concede ejecución al rol del servidor. Las tablas están en un esquema privado.
2. Despliega [la función de salas](../tools/watch_party/supabase/party.ts) como `party` con verificación JWT del gateway desactivada. La función valida la clave publicable mediante la cabecera `apikey` y las credenciales temporales en cada solicitud. Usa las variables que inyecta Supabase en el entorno del servidor. No incluyas credenciales de servidor en Eri ni en la web.
3. Publica solo [el directorio de invitaciones](../tools/watch_party/invite) en Vercel como sitio estático. Usa una dirección estable HTTPS sin barra final.
4. Las opciones de compilación `ERI_PARTY_PROJECT`, `ERI_PARTY_PUBLIC_KEY` y `ERI_PARTY_SITE` reciben respectivamente la referencia de proyecto, la clave publicable y el origen HTTPS de las invitaciones. Admite `--dart-define`. En compilaciones sin configuración la opción de Internet permanece oculta. Las demás modalidades siguen disponibles.

### Comprobación por Internet

La [página de invitaciones](https://eri-watch-party.vercel.app/) funciona sin registro. Para comprobar el servicio desde el repositorio, tras resolver las dependencias de Flutter ejecuta `dart run tools/watch_party/verify_online.dart`. La prueba crea una sala real y dos reproductores simulados, espera la conexión privada, confirma las órdenes antes y después de la renovación y cierra la sala. No envía invitaciones a terceros.

Para medir el desfase con dos relojes simulados, ejecuta `dart run tools/watch_party/measure_online.dart`. Se introduce un retraso de 180 ms al arrancar el invitado en tres pasadas y se toman 80 muestras por pasada a intervalos de 100 ms. El tiempo de entrega de cada orden se registra por separado. La prueba usa Supabase real y omite la decodificación y la presentación en pantalla.

El ensayo opcional `dart run tools/watch_party/verify_online.dart --rooms=16` ocupa temporalmente las 16 salas. Ejecútalo solo en una instancia dedicada y libre. Abre cuatro parejas por tanda, espera a que estén los 32 clientes, envía un salto distinto a cada sala y verifica su cierre. Las pruebas locales se ejecutan con `flutter test test/watch_party_test.dart test/watch_party_online_test.dart test/watch_party_realtime_test.dart test/watch_party_dialog_test.dart` y no crean salas externas.

## Probar en la misma red

1. Abre el mismo episodio en dos dispositivos con esta versión de Eri. Espera a que el vídeo cargue y aparezca su duración.
2. En los controles del primer reproductor, pulsa el icono de grupo **Watch Party** y elige **Red local** y **Crear sala**. Si hay varias interfaces, selecciona la IP que los demás puedan alcanzar y vuelve a pulsar **Crear sala**.
3. Pulsa **Copiar invitación** y comparte el código completo en privado. En el otro reproductor, elige **Unirme**, pega el código, comprueba el destino y pulsa **Unirme a la sala**.
4. El anfitrión controla la reproducción, las pausas, la posición, la velocidad y los cambios de episodio. Cada persona puede ajustar el volumen y los subtítulos localmente. **Sincronizar ahora** solicita una nueva muestra de tiempo.
5. **Cerrar** oculta el diálogo. **Salir de la sala** devuelve el control al invitado. **Finalizar sala** desconecta a los invitados. Cerrar el reproductor del anfitrión también cierra la sala.

La conexión local usa WebSocket sin cifrar en una dirección IPv4 privada. El código incluye la dirección y el puerto del anfitrión. Úsalo solo en redes de confianza donde los equipos puedan comunicarse entre sí. Las redes de invitados con aislamiento entre dispositivos pueden impedir la conexión. Comparte el código únicamente con quienes quieras invitar.

## Invitar por Discord

En una sala que hayas creado, pulsa **Invitar por Discord**. En Android, elige Discord en el menú de compartir y selecciona el chat privado. En escritorio, Eri copia el mensaje y abre los mensajes directos de Discord en el navegador. Pégalo en el chat y confirma el envío. La persona invitada puede pegar el mensaje completo o solo el código en **Unirme**.

La invitación contiene el código de acceso y, en red local, la IP del anfitrión. Compártela solo con las personas que quieras invitar. Eri no publica el código en tu perfil ni lo añade a la URL de Discord. Esta opción funciona independientemente de Rich Presence.

## Coincidencia de episodios

Eri busca la misma edición y número de episodio en la lista local de cada persona. Si falta esa identificación, requiere la misma fuente, ficha, grupo y etiqueta de episodio. Las posiciones en las listas pueden ser distintas. El anfitrión solo puede seleccionar episodios ya presentes en la lista de cada invitado.

Los identificadores ambiguos y las diferencias de duración superiores a cuatro segundos impiden la sincronización. Si aparece el aviso de incompatibilidad, sal de la sala, abre el mismo episodio y edición y vuelve a unirte. Dos montajes distintos con duración parecida pueden requerir seleccionar la misma fuente manualmente.

Esta versión se limita a episodios completos del reproductor nativo. Quedan fuera la reproducción web, DLNA, torrents, archivos descargados y los episodios delimitados dentro de un vídeo más largo. Mantén Eri en primer plano durante la sesión.

## Conexión entre redes distintas

Como alternativa al servicio gestionado, para usar **Servidor WSS**, el operador debe proporcionar un servidor de confianza. No hay un servidor público preconfigurado. Con el SDK de Flutter del proyecto, desde la raíz del repositorio, ejecuta los siguientes comandos.

```sh
flutter pub get
dart run tools/watch_party/relay.dart 8787
```

El proceso escucha en `127.0.0.1:8787/party`. Publica esa ruta detrás de un proxy compatible con WebSocket y TLS con certificado válido. En el reproductor del anfitrión, escribe la dirección completa con el formato `wss://tu-dominio.example/party`. Los invitados reciben el destino en el código y pueden revisarlo antes de conectarse. Usa un servidor privado o con acceso restringido. El proceso permite crear salas a cualquiera que pueda conectarse, hasta 32 salas simultáneas.

El servidor mantiene las salas en memoria. Recibe identificadores de sala, la clave del anfitrión, el identificador derivado del episodio, la duración, la posición, la velocidad y el estado de reproducción. El operador puede ver estos datos y la dirección de red de los participantes. WSS cifra el transporte hasta el servidor. El protocolo de la sala no envía el archivo de vídeo, su URL, el título, las cookies ni las cabeceras del proveedor.

### Instalar sin Flutter en el servidor

En una máquina Linux x86-64 con Dart y Python 3, ejecuta `bash tools/watch_party/package_linux.sh` desde la raíz del proyecto. Encontrarás el paquete en `build/eri-watch-party-linux-x86_64.tar.gz`. Incluye el ejecutable, una unidad de systemd, un ejemplo de configuración de Caddy, sumas de verificación y código fuente. Consulta la [guía de instalación](../tools/watch_party/INSTALAR.md) para verificar el servicio con dos clientes antes de crear la primera sala.

## Comprobación

```sh
flutter test test/watch_party_test.dart test/watch_party_dialog_test.dart test/watch_party_online_test.dart
node --test tools/watch_party/test_*.mjs test/watch_party_postgres.test.cjs
```

En Linux con libmpv instalado, ejecuta también `ERI_NATIVE_SHUTDOWN_TEST=1 flutter test test/native_player_shutdown_test.dart`. Esta prueba adicional abre dos vídeos locales distintos en dos instancias de libmpv sin pantalla ni altavoces. El registro `ERI_PARTY_NATIVE` muestra la diferencia observada en tres instantes, sin medir la entrega de fotogramas a dos pantallas físicas.

Las pruebas de sesión utilizan conexiones WebSocket reales en la misma máquina y reproductores simulados. También comprueban el diálogo en horizontal y vertical. En LAN y servidor WSS, las muestras periódicas se solicitan cada tres segundos durante la reproducción, diez en pausa y uno si el anfitrión está cargando. Las acciones consecutivas se agrupan en ventanas de 85 ms. El invitado estima el retardo con la mitad del tiempo de ida y vuelta y corrige diferencias mayores de 450 ms en reproducción o 120 ms en pausa. Estos valores son umbrales de corrección, no garantías de precisión.

Para validar con equipos reales, compara los relojes de reproducción al unirte, después de una pausa, tras avanzar un minuto y después de cambiar de episodio. Interrumpe brevemente la red del invitado y comprueba que se pausa al detectar la desconexión y vuelve a la posición actual al reconectar. Se permiten hasta siete reintentos para recuperar una sesión de Internet ya establecida y cinco para la conexión inicial, la red local o el servidor WSS. Por último, finaliza la sala y comprueba que el código anterior ya no permite unirse. Registra versiones de Eri y sistema, tipo de red, diferencia de tiempo observada y cualquier pausa inesperada. Omite los códigos de invitación y los datos de red privados.
