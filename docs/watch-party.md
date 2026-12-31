# Watch Party en Eri

Dos o más personas pueden ver juntas una serie desde el reproductor nativo. Cada una necesita acceso al episodio en su dispositivo. La sala admite un anfitrión y hasta diez invitados.

## Internet con Vercel y Supabase

En [Android](android-mobile.md), usa la versión **0.1.30** o posterior. Toca la puerta de la barra superior para crear una sala o pegar una invitación. Si ya tienes un episodio abierto, usa el icono de grupo del reproductor.

En Windows y Linux, actualicen todos a **0.1.14 o posterior** y cuenten con la misma fuente compatible. Pueden entrar desde Inicio. La reproducción la realiza cada equipo.

1. En la barra de arriba, pulsa **Unirse a sala** y elige **Internet → Crear sala**. También puedes hacerlo en el reproductor nativo. Comparte **Copiar invitación** en privado o invita a una amistad desde el panel.
2. El invitado abre el enlace en el navegador, elige abrir Eri y confirma **Unirme a la sala**. Las invitaciones de amigos también aparecen en la campana. Si usas la edición portátil sin registro de enlaces, pega la invitación completa en la barra de Eri. Se admiten los enlaces antiguos y los códigos que empiezan por `ERI2.`.
3. Abre un anime en el escritorio del anfitrión. Los invitados pasan a la misma ficha desde Inicio. Cuando todos la tengan lista, elige el episodio. Al cambiar de episodio, la reproducción queda en pausa hasta que los reproductores hayan confirmado la edición, la duración y la posición. Los avisos de una selección anterior se descartan.
4. Si aparece **Revisar sala**, comprueba la extensión en los dos equipos, la edición y el episodio. Tras corregir el problema pulsa **Volver a intentar**. El anfitrión ve cuántos invitados faltan. Si alguien no puede cargar la serie puede salir de la sala para que los demás sigan. Los clientes antiguos pueden carecer de la confirmación de carga.
5. Puedes cerrar el vídeo para elegir otra serie sin perder la sala del anfitrión. **Finalizar sala** desconecta a los invitados y los devuelve a Inicio. Si el anfitrión pierde la conexión, el servicio espera a que se recupere o expire la sesión.

El panel indica cuántas personas hay de 11 plazas y muestra el tipo de conexión. El código está oculto al abrir el panel. **Mostrar código** permite revisarlo. En **Unirme**, usa **Pegar invitación** para leer el portapapeles y comprueba el destino antes de pulsar **Unirme a la sala**.

La [página de invitación](https://eri-watch-party.vercel.app/sala) lee el código en el fragmento del enlace y lo elimina de la barra de direcciones. El código no forma parte de la petición HTTP a Vercel. El destinatario y la aplicación de mensajería elegida sí reciben el enlace. Cualquier persona que conozca el código privado de una sala activa puede entrar mientras haya plazas.

Los clientes usan identificadores aleatorios por sesión. **Mostrar mi perfil en la sala** permite compartir el nombre y el color del avatar con los demás participantes. De forma predeterminada entras sin mostrar el perfil. En una sala de Internet, puedes [invitar a tus amigos](community.md) desde el reproductor.

Durante la sesión, Eri registra el avance de cada persona en su propio perfil al pausar y a intervalos de unos 30 segundos mientras avanza la reproducción. Si ese perfil tiene activada la sincronización, los cambios se incorporan a su biblioteca cifrada.

El destino de navegación incluye el identificador de la fuente, la ficha y, al reproducir, las claves de grupo y episodio. El cliente lo cifra con AES-GCM y una clave derivada del secreto de sala. Se valida cada destino contra las rutas de catálogo admitidas y la extensión instalada. El cliente resuelve el vídeo localmente y rechaza rutas de archivos, direcciones arbitrarias y fuentes para adultos.

La función de Supabase valida el código de sala y la credencial temporal de cada participante. El servidor almacena sus huellas, el último estado, el identificador derivado del episodio, la última selección cifrada, las confirmaciones de carga y el tiempo de vigencia. Supabase recibe las direcciones de red al procesar las conexiones. La página de Vercel no recibe estados de reproducción.

Mientras se esperan confirmaciones, la sesión consulta el estado aproximadamente cada dos segundos. El anfitrión publica la posición y los cambios de reproducción directamente en un canal privado de Supabase Realtime. Los invitados escuchan. Eri confirma el acceso al entrar, conserva una copia del estado para la reconexión y comprueba el desfase localmente. Renueva la sesión aproximadamente cada 30 segundos si el canal está conectado y, si hay invitados, transmite una referencia cada 10 segundos. Si se interrumpe Realtime, durante la reconexión consulta el estado cada cuatro segundos. Las salas expiran tras 70 segundos sin contacto del anfitrión o al alcanzar seis horas. La limpieza se ejecuta cada minuto. El servicio gestionado limita las salas activas a 16 con un máximo de diez invitados por sala. El servidor propio tiene límites independientes.

### Estabilidad de la reproducción

Las acciones de reproducción y pausa tienen prioridad. Al arrastrar el control de posición se agrupan los cambios y se conserva la posición final. Eri guarda una copia para la reconexión con un intervalo mínimo de 750 ms entre escrituras consecutivas de posición cuando se usa Realtime. El canal sigue llevando las órdenes mientras se actualiza esa copia.

El invitado estima el tiempo de tránsito con la mitad del viaje de ida y vuelta de cada extremo. Al reanudar, el anfitrión envía una muestra adicional tras 800 ms. Si los dos están reproduciendo y la diferencia es de 90 a 450 ms, el invitado puede acelerar o frenar un 4 % (5 % si supera 200 ms) durante un máximo de 6,5 segundos por ajuste. Las correcciones afectan al decodificador y conservan la preferencia de velocidad. Las diferencias mayores de 450 ms en reproducción o 120 ms en pausa se corrigen mediante un salto. Al reanudar, Eri mide la diferencia cuando el reproductor empieza a avanzar y evita volver a buscar el fotograma por retrasos pequeños.

Si falla una petición HTTP con el canal activo, Eri reintenta la petición antes de interrumpir la reproducción. Si se corta el canal, mantiene la copia HTTPS y vuelve a suscribirse con espera progresiva. Cuando se pierde toda la conexión, el invitado se pausa y la sesión intenta volver con la misma plaza. **Reintentar ahora** acorta la espera. Una sala caducada requiere una invitación nueva.

### Configurar otra instalación

1. En un proyecto Supabase dedicado aplica una vez [el esquema](../tools/watch_party/supabase/schema.sql), incluida la tarea de limpieza. Aplica después [roster.sql](../tools/watch_party/supabase/roster.sql) para habilitar los nombres y colores opcionales y [la migración de navegación](../supabase/migrations/20261214042125_eri_shared_navigation.sql) para guardar la selección y las confirmaciones. Aplica después [la migración de espera de participantes](../supabase/migrations/20261214090100_party_readiness.sql). Las salas con navegación compartida requieren invitados compatibles. La función SQL solo concede ejecución al rol del servidor. Las tablas están en un esquema privado.
2. Despliega [la función de salas](../tools/watch_party/supabase/party.ts) como `party` con verificación JWT del gateway desactivada. La función valida la clave publicable mediante la cabecera `apikey` y las credenciales temporales en cada solicitud. Usa las variables que inyecta Supabase en el entorno del servidor. No incluyas credenciales de servidor en Eri ni en la web.
3. Prepara el [sitio complementario](web.md) y publica el contenido generado en `build/eri-web` en Vercel. Usa una dirección estable HTTPS sin barra final.
4. Las opciones de compilación `ERI_PARTY_PROJECT`, `ERI_PARTY_PUBLIC_KEY` y `ERI_PARTY_SITE` reciben respectivamente la referencia de proyecto, la clave publicable y el origen HTTPS de las invitaciones. Admite `--dart-define`. En compilaciones sin configuración la opción de Internet permanece oculta. Las demás modalidades siguen disponibles.

### Comprobación por Internet

La [página de invitaciones](https://eri-watch-party.vercel.app/) funciona sin registro. Para comprobar el servicio desde el repositorio, tras resolver las dependencias de Flutter ejecuta `dart run tools/watch_party/verify_online.dart`. La prueba crea una sala real y dos reproductores simulados, espera la conexión privada, confirma las órdenes antes y después de la renovación y cierra la sala. No envía invitaciones a terceros.

Para probar el recorrido de tres clientes desde Inicio, el cambio de anime, las selecciones sucesivas, la espera de un reproductor lento y el cierre, ejecuta `dart run tools/watch_party/verify_navigation.dart`. Para una prueba en bucle local usa `flutter test test/room_navigation_test.dart`.

Para medir el desfase con dos relojes simulados, ejecuta `dart run tools/watch_party/measure_online.dart`. Se introduce un retraso de 180 ms al arrancar el invitado en tres pasadas y se toman 80 muestras por pasada a intervalos de 100 ms. El tiempo de entrega de cada orden se registra por separado. La prueba usa Supabase real y omite la decodificación y la presentación en pantalla.

El ensayo opcional `dart run tools/watch_party/verify_online.dart --rooms=16` ocupa temporalmente las 16 salas. Ejecútalo solo en una instancia dedicada y libre. Abre cuatro parejas por tanda, espera a que estén los 32 clientes, envía un salto distinto a cada sala y verifica su cierre. Las pruebas locales se ejecutan con `flutter test test/watch_party_test.dart test/watch_party_online_test.dart test/watch_party_realtime_test.dart test/watch_party_dialog_test.dart` y no crean salas externas.

## Probar en la misma red

1. Abre Eri en dos equipos de confianza. Pueden empezar en Inicio.
2. En el primer equipo, pulsa **Unirse a sala** o el icono de grupo **Watch Party** y elige **Red local** y **Crear sala**. Si hay varias interfaces, selecciona la IP que los demás puedan alcanzar y vuelve a pulsar **Crear sala**.
3. Pulsa **Copiar invitación** y comparte el código completo en privado. En el otro equipo, elige **Unirse a sala**, pega el código, comprueba el destino y pulsa **Unirme a la sala**.
4. El anfitrión controla la reproducción, las pausas, la posición, la velocidad y los cambios de episodio. Cada persona puede ajustar el volumen y los subtítulos localmente. **Sincronizar ahora** solicita una nueva muestra de tiempo.
5. **Cerrar** oculta el diálogo. **Salir de la sala** devuelve el control al invitado. **Finalizar sala** desconecta a los invitados. El anfitrión puede volver a la ficha sin cerrar la sala.

La conexión local usa WebSocket sin cifrar en una dirección IPv4 privada. El código incluye la dirección y el puerto del anfitrión. Úsalo solo en redes de confianza donde los equipos puedan comunicarse entre sí. Las redes de invitados con aislamiento entre dispositivos pueden impedir la conexión. Comparte el código únicamente con quienes quieras invitar.

## Invitar por Discord

Para compartir una sala desde tu actividad, usa Eri con los [controles de Discord](discord.md) en ambos equipos. Abre Discord de escritorio y activa **Mostrar actividad en Discord**, **Mostrar título, episodio y progreso** y **Mostrar botones en Discord**. Crea una sala de Internet y reproduce un episodio compatible. En el reproductor, abre **Watch Party → Acceso desde Discord**.

| Modo | Qué verá la otra persona |
| --- | --- |
| **Oculta** | Es el inicio de cada sala. La actividad puede mostrar la serie y el episodio. La sala queda fuera del perfil. |
| **Con solicitud** | **Solicitar unirse** abre Eri y permite escribir un nombre. El anfitrión acepta o rechaza la petición en Watch Party. Discord no verifica el nombre. |
| **Pública** | **Unirse a la sala** permite entrar tras confirmar en Eri, mientras haya plazas. Cualquiera que tenga el enlace puede usarlo. |

Para que las personas del servidor encuentren tu sala, [vincula el servidor desde `/eri sala`](discord.md#vincular-un-servidor) una vez por perfil. La sala solo aparece mientras tenga lugares y se comparta desde el reproductor. Cada nueva sala empieza oculta. Pulsa **Actualizar** en Discord para consultar los cambios.

Con el acceso activo, el botón para copiar el enlace y **Invitar por Discord** respetan el modo elegido. El enlace cambia al cambiar de modo. Se retira al llenar la sala, ocultarla o dejar de compartir la reproducción. Las personas que ya obtuvieron acceso pueden volver mientras la sala siga activa. **Finalizar sala** cierra el acceso para todos.

**Mostrar invitación privada** permite ver y copiar el código de entrada directa. Compártelo solo con personas de confianza, pues evita la solicitud. Con la sala oculta, **Invitar por Discord** usa la invitación privada. En red local esta incluye la IP del anfitrión.

Para enviar una invitación manual en escritorio, Eri copia el enlace y abre tus mensajes directos de Discord. Tú eliges el chat, pegas el enlace y confirmas el envío. En Android, elige Discord en el menú de compartir. El destinatario también puede pegar la invitación en **Unirme** dentro de Eri.

## Coincidencia de episodios

Eri busca la misma edición y número de episodio en la lista local de cada persona. Si falta esa identificación, requiere la misma fuente, ficha, grupo y etiqueta de episodio. Las posiciones en las listas pueden ser distintas. Para el seguimiento automático de fichas, el invitado necesita tener disponible la misma extensión. El protocolo anterior de reproducción manual sigue comprobando las listas locales.

Los identificadores ambiguos y las diferencias de duración superiores a cuatro segundos impiden la sincronización. Si aparece el aviso de incompatibilidad, elige la misma edición en ambos dispositivos y reintenta la sincronización. Dos montajes distintos con duración parecida pueden requerir seleccionar la misma fuente manualmente.

Esta versión se limita a episodios completos del reproductor nativo. Quedan fuera la reproducción web, DLNA, torrents, archivos descargados y los episodios delimitados dentro de un vídeo más largo. Mantén Eri en primer plano durante la sesión.

## Conexión entre redes distintas

Como alternativa al servicio gestionado, para usar **Servidor WSS**, el operador debe proporcionar un servidor de confianza. No hay un servidor público preconfigurado. Con el SDK de Flutter del proyecto, desde la raíz del repositorio, ejecuta los siguientes comandos.

```sh
flutter pub get
dart run tools/watch_party/relay.dart 8787
```

El proceso escucha en `127.0.0.1:8787/party`. Publica esa ruta detrás de un proxy compatible con WebSocket y TLS con certificado válido. En el reproductor del anfitrión, escribe la dirección completa con el formato `wss://tu-dominio.example/party`. Los invitados reciben el destino en el código y pueden revisarlo antes de conectarse. Usa un servidor privado o con acceso restringido. El proceso permite crear salas a cualquiera que pueda conectarse, hasta 32 salas simultáneas.

Utiliza la versión actual del servidor para que retransmita la selección cifrada y las confirmaciones de carga. El servidor mantiene las salas en memoria. Recibe identificadores de sala, la clave del anfitrión, el identificador derivado del episodio, la duración, la posición, la velocidad y el estado de reproducción. El operador puede ver estos datos y la dirección de red de los participantes. WSS cifra el transporte hasta el servidor. El protocolo de la sala no envía el archivo de vídeo, su URL, el título, las cookies ni las cabeceras del proveedor.

### Instalar sin Flutter en el servidor

En una máquina Linux x86-64 con Dart y Python 3, ejecuta `bash tools/watch_party/package_linux.sh` desde la raíz del proyecto. Encontrarás el paquete en `build/eri-watch-party-linux-x86_64.tar.gz`. Incluye el ejecutable, una unidad de systemd, un ejemplo de configuración de Caddy, sumas de verificación y código fuente. Consulta la [guía de instalación](../tools/watch_party/INSTALAR.md) para verificar el servicio con dos clientes antes de crear la primera sala.

## Comprobación

```sh
flutter test test/watch_party_test.dart test/watch_party_dialog_test.dart test/watch_party_online_test.dart
node --test tools/watch_party/test_*.mjs test/watch_party_postgres.test.cjs
```

En Linux, `ERI_NATIVE_OFFLINE_TEST=1 flutter test test/desktop_room_flow_test.dart` comprueba con dos reproductores libmpv las rutas, la recuperación ante una fuente ausente, la espera antes de ambos episodios y la salida a Inicio. Puedes indicar la ruta a libmpv en `ERI_TEST_LIBMPV`. Ejecuta también `ERI_NATIVE_SHUTDOWN_TEST=1 flutter test test/native_player_shutdown_test.dart`. Esta prueba adicional abre dos vídeos locales distintos en dos instancias de libmpv sin pantalla ni altavoces. El registro `ERI_PARTY_NATIVE` muestra la diferencia observada en tres instantes, sin medir la entrega de fotogramas a dos pantallas físicas.

Las pruebas de sesión utilizan conexiones WebSocket reales en la misma máquina y reproductores simulados. También comprueban el diálogo en horizontal y vertical. En LAN y servidor WSS, las muestras periódicas se solicitan cada tres segundos durante la reproducción, diez en pausa y uno si el anfitrión está cargando. Las acciones consecutivas se agrupan en ventanas de 85 ms. El invitado estima el retardo con la mitad del tiempo de ida y vuelta y corrige diferencias mayores de 450 ms en reproducción o 120 ms en pausa. Estos valores son umbrales de corrección, no garantías de precisión.

Para validar con equipos reales, compara los relojes de reproducción al unirte, después de una pausa, tras avanzar un minuto y después de cambiar de episodio. Interrumpe brevemente la red del invitado y comprueba que se pausa al detectar la desconexión y vuelve a la posición actual al reconectar. Se permiten hasta siete reintentos para recuperar una sesión de Internet ya establecida y cinco para la conexión inicial, la red local o el servidor WSS. Por último, finaliza la sala y comprueba que el código anterior ya no permite unirse. Registra versiones de Eri y sistema, tipo de red, diferencia de tiempo observada y cualquier pausa inesperada. Omite los códigos de invitación y los datos de red privados.
