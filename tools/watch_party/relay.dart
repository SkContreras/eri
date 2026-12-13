import 'dart:async';
import 'dart:io';

import 'package:jiruhub/services/watch_party/protocol.dart';
import 'package:jiruhub/services/watch_party/relay.dart';

import 'check.dart';

Future<void> main(List<String> args) async {
  if ((args.length == 2 || args.length == 4 && args[2] == '--ca') &&
      args.first == '--check') {
    final endpoint = PartyInvite.server(args[1]);
    if (endpoint != null) {
      try {
        await checkRelay(endpoint, ca: args.length == 4 ? args.last : null);
      } catch (_) {
        stderr.writeln(
          'La prueba no pudo sincronizar los clientes. Revisa el servicio, el certificado y la ruta /party.',
        );
        exitCode = 1;
      }
      return;
    }
  }
  final port = args.isEmpty ? 8787 : int.tryParse(args.first);
  if (args.length > 1 || port == null || port < 1 || port > 65535) {
    stderr.writeln(
      'Uso: eri-watch-party [puerto] | --check wss://dominio/party [--ca archivo.pem]',
    );
    exitCode = 64;
    return;
  }
  final server = await PartyRelay.bind(
    InternetAddress.loopbackIPv4,
    port: port,
  );
  stdout.writeln('Eri Watch Party · ws://127.0.0.1:${server.port}/party');
  final done = Completer<void>();
  void stop(ProcessSignal _) {
    if (!done.isCompleted) done.complete();
  }

  final interrupt = ProcessSignal.sigint.watch().listen(stop);
  final terminate = Platform.isWindows
      ? null
      : ProcessSignal.sigterm.watch().listen(stop);
  await done.future;
  await interrupt.cancel();
  await terminate?.cancel();
  await server.close();
}
