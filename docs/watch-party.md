# Watch Party en Eri

Dos o más personas pueden ver juntas una serie desde el reproductor nativo. Cada una necesita acceso al episodio en su dispositivo. La sala admite un anfitrión y hasta diez invitados.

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

Para usar **Servidor WSS**, el operador debe proporcionar un servidor de confianza. No hay un servidor público preconfigurado. Con el SDK de Flutter del proyecto, desde la raíz del repositorio, ejecuta los siguientes comandos.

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
flutter test test/watch_party_test.dart test/watch_party_dialog_test.dart
```

En Linux con libmpv instalado, ejecuta también `ERI_NATIVE_SHUTDOWN_TEST=1 flutter test test/native_player_shutdown_test.dart`. Esta prueba adicional abre dos vídeos locales distintos en dos instancias de libmpv sin pantalla ni altavoces. El registro `ERI_PARTY_NATIVE` muestra la diferencia observada en tres instantes, sin medir la entrega de fotogramas a dos pantallas físicas.

Las pruebas de sesión utilizan conexiones WebSocket reales en la misma máquina y reproductores simulados. También comprueban el diálogo en horizontal y vertical. Las muestras periódicas se solicitan cada tres segundos durante la reproducción, diez en pausa y uno si el anfitrión está cargando. Las acciones consecutivas se agrupan en ventanas de 85 ms. El invitado estima el retardo con la mitad del tiempo de ida y vuelta y corrige diferencias mayores de 450 ms en reproducción o 120 ms en pausa. Estos valores son umbrales de corrección, no garantías de precisión.

Para validar con equipos reales, compara los relojes de reproducción al unirte, después de una pausa, tras avanzar un minuto y después de cambiar de episodio. Interrumpe brevemente la red del invitado y comprueba que se pausa al detectar la desconexión y vuelve a la posición actual al reconectar. Se permiten cinco reintentos con espera progresiva. Por último, finaliza la sala y comprueba que el código anterior ya no permite unirse. Registra versiones de Eri y sistema, tipo de red, diferencia de tiempo observada y cualquier pausa inesperada. Omite los códigos de invitación y los datos de red privados.
