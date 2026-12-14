# Servidor de Watch Party para Linux x86-64

El servidor coordina las salas en memoria. Los vídeos se reproducen en cada dispositivo. Para ver juntos un episodio en la misma red puedes crear una sala desde la propia app sin instalar este servicio.

## Probar el paquete

Descomprime el paquete en Linux x86-64. Dentro de la carpeta del paquete comprueba las sumas y arranca el proceso de prueba como usuario normal.

```sh
sha256sum --check SHA256SUMS
./eri-watch-party 8787
```

En otra terminal abierta en la misma carpeta, comprueba la sala local.

```sh
./eri-watch-party --check ws://127.0.0.1:8787/party
```

El resultado esperado es `OK · WS · 2 clientes · 7300 ms`. El valor 7300 es la posición de prueba que debe alcanzar el invitado. Detén el proceso de la primera terminal con Ctrl+C antes de activar el servicio.

## Instalar con systemd

El servidor escucha solo en la interfaz local. Los comandos siguientes instalan el ejecutable y la unidad incluida. Las opciones de instalación evitan sobrescribir una versión previa sin conservar una copia.

```sh
sudo install -b -m 0755 eri-watch-party /usr/local/bin/eri-watch-party
sudo install -b -m 0644 eri-watch-party.service /etc/systemd/system/eri-watch-party.service
sudo systemctl daemon-reload
sudo systemctl enable --now eri-watch-party.service
systemctl status eri-watch-party.service
/usr/local/bin/eri-watch-party --check ws://127.0.0.1:8787/party
```

## Acceso desde otras redes

1. Prepara un nombre de dominio que apunte al servidor y un proxy con TLS y soporte para WebSocket. El archivo `Caddyfile.example` contiene un bloque para Caddy 2. Sustituye `party.example.org` por tu dominio y agrega el bloque a la configuración del proxy. Mantén intactos los demás sitios.
2. Si utilizas Caddy como servicio con su configuración estándar, valida y recarga con los comandos siguientes. Para un certificado público, configura el dominio y la conectividad que requiera el proveedor de certificados. Mantén el puerto 8787 reservado al equipo local.

```sh
sudo caddy validate --config /etc/caddy/Caddyfile
sudo systemctl reload caddy
/usr/local/bin/eri-watch-party --check wss://party.example.org/party
```

3. Verifica que la salida indique `OK · WSS · 2 clientes · 7300 ms`. Desde Eri selecciona **Servidor WSS**, introduce esa misma dirección y crea una sala. Comprueba también la conexión desde una segunda red.
4. Para una prueba aislada con una autoridad certificadora privada, la herramienta de diagnóstico acepta `--ca ruta/al-certificado-publico.pem` después de la URL. Solo afecta a ese proceso de prueba. Eri necesita un certificado de confianza en los dispositivos.

El ejemplo dirige el tráfico a una instancia del servidor. Quien alcance el servicio podrá crear una sala. Para limitar el acceso, úsalo en una red privada entre los dispositivos autorizados o restringe el acceso en el proxy. Cada sala admite un anfitrión y diez invitados, con un máximo de 32 salas. Al detener el proceso se cierran las salas. No publiques los códigos de invitación.

## Retirar el servicio

Quita el bloque de este dominio del proxy y recarga su configuración. Para detener el proceso y desactivar el arranque automático usa `sudo systemctl disable --now eri-watch-party.service`. Conserva los archivos si vas a reinstalarlo.

## Código

El directorio `source` del paquete contiene los archivos Dart utilizados para compilar el servidor y un proyecto mínimo. Para reconstruir el binario con Dart 3.14, entra en ese directorio, ejecuta `dart pub get` y luego `dart compile exe tools/watch_party/relay.dart -o eri-watch-party`. También se puede compilar desde la raíz de Eri tras ejecutar `flutter pub get`.

- [Código de Eri](https://github.com/SkContreras/eri/tree/feat/watch-party)
- [Proxy inverso de Caddy](https://caddyserver.com/docs/caddyfile/directives/reverse_proxy)
- [HTTPS automático de Caddy](https://caddyserver.com/docs/automatic-https)
