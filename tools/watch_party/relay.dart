import 'dart:async';
import 'dart:io';

import 'package:jiruhub/services/watch_party/relay.dart';

Future<void> main(List<String> args) async {
  final port = args.isEmpty ? 8787 : int.parse(args.single);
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
