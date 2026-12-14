import 'dart:async';
import 'dart:io';

import 'package:dart_discord_presence/dart_discord_presence.dart';

/// The packaged client uses a private subdirectory of XDG_RUNTIME_DIR.
/// Keep the library's native path first, with a fallback scoped to its
/// handshake. No symlinks or global environment changes are necessary.
Future<void> connectDiscord(DiscordRPC client, String applicationId) {
  final root = Platform.environment['XDG_RUNTIME_DIR'];
  if (!Platform.isLinux ||
      root == null ||
      !root.startsWith('/') ||
      root == '/' ||
      root == '/tmp') {
    return client.initialize(applicationId);
  }
  return withDiscordSockets(root, () => client.initialize(applicationId));
}

Future<T> withDiscordSockets<T>(String root, Future<T> Function() handshake) {
  final parent = Zone.current;
  final pattern = RegExp(r'^discord-ipc-[0-9]$');
  return IOOverrides.runZoned(
    handshake,
    socketConnect:
        (host, port, {sourceAddress, int sourcePort = 0, timeout}) async {
          Future<Socket> connect(Object? address) => parent.run(
            () => Socket.connect(
              address,
              port,
              sourceAddress: sourceAddress,
              sourcePort: sourcePort,
              timeout: timeout,
            ),
          );
          try {
            return await connect(host);
          } on SocketException {
            if (host is! InternetAddress ||
                host.type != InternetAddressType.unix ||
                port != 0 ||
                !host.address.startsWith('$root/')) {
              rethrow;
            }
            final name = host.address.substring(root.length + 1);
            if (!pattern.hasMatch(name)) rethrow;
            for (final folder in const [
              'app/com.discordapp.Discord',
              'snap.discord',
            ]) {
              try {
                return await connect(
                  InternetAddress(
                    '$root/$folder/$name',
                    type: InternetAddressType.unix,
                  ),
                );
              } on SocketException {
                // This packaging of Discord is not running.
              }
            }
            rethrow;
          }
        },
  );
}
