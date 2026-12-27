// Standalone launcher. Compile with "dart compile exe" on Windows x64.
// It never changes security settings, reads a user profile or sends a report.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'revision.dart';

const candidates = ['control', 'estable', 'experimental'];
const deadline = Duration(seconds: 90);
typedef Report = Map<String, dynamic>;

String verdict(Report report, String channel, {required bool simulated}) {
  if (report['schema'] != 1 ||
      report['channel'] != channel ||
      report['mode'] != (simulated ? 'simulated' : 'live')) {
    return 'invalid';
  }
  if (report['commit'] != source) return 'wrong-version';
  if (report['status'] == 'unconfirmed') return 'unconfirmed';
  if (report['status'] != 'passed') return 'failed';
  final raw = report['services'];
  if (!simulated &&
      (report['driverRunningAtChecks'] != true ||
          report['samePolicyThroughout'] != true ||
          raw is! List ||
          raw.length < 4 ||
          !raw.every(
            (dynamic check) => check is Map && check['vgk'] == 'running',
          ))) {
    return 'unconfirmed';
  }
  if (report['stage'] != 'finish' ||
      report['errors'] != 0 ||
      report['preloads'] != 0 ||
      report['paletteReadbacks'] != 0 ||
      report['hwdec'] != 'no' ||
      report['decoded'] != 30 ||
      (report['videoMs'] as int) < 1500 ||
      (report['frames'] as int) <= 0) {
    return 'incomplete';
  }
  for (final key in [
    'servicePoll',
    'pollRoundTrip',
    'offlineClose',
    'playbackShutdown',
    'nativeDisposals',
  ]) {
    final timing = report['timings'][key];
    if (timing is! Map ||
        (timing['count'] as int) == 0 ||
        (timing['failed'] != 0 && !(simulated && key == 'servicePoll'))) {
      return 'incomplete';
    }
  }
  return 'passed';
}

Future<Report> runCase(
  Directory root,
  Directory output,
  String channel,
  int round, {
  required bool simulated,
}) async {
  final folder = Directory.fromUri(output.uri.resolve('$round-$channel/'))
    ..createSync();
  final exe = File.fromUri(root.uri.resolve('$channel/sameeri.exe'));
  final report = File.fromUri(folder.uri.resolve('report.json'));
  final watch = Stopwatch()..start();
  var status = 'launch-error';
  var phase = 'startup';
  var code = -1;
  Report results = {};
  try {
    final child = await Process.start(exe.path, [
      '--sameeri-probe',
      if (simulated) '--simulate',
    ], workingDirectory: folder.path);
    unawaited(child.stdout.drain<void>());
    unawaited(child.stderr.drain<void>());
    try {
      code = await child.exitCode.timeout(deadline);
      status = code == 0 ? 'no-report' : 'unexpected-exit';
    } on TimeoutException {
      status = 'timeout';
      // Only the dedicated child we just launched, never a process by name.
      child.kill();
      code = await child.exitCode.timeout(const Duration(seconds: 5));
    }
    if (report.existsSync()) {
      results = jsonDecode(report.readAsStringSync()) as Report;
      phase = results['stage'] as String;
      if (status == 'no-report') {
        status = verdict(results, channel, simulated: simulated);
      }
    }
  } catch (_) {
    if (status != 'launch-error' && status != 'timeout') status = 'invalid';
  }
  return {
    'round': round,
    'channel': channel,
    'mode': simulated ? 'simulated' : 'live',
    'result': status,
    'phase': phase,
    'exitCode': code,
    'processMs': watch.elapsedMilliseconds,
    'flutter': results['flutter'],
    'renderer': results['renderer'],
    'frames': results['frames'],
    'frameP95Us': results['frameP95Us'],
    'framesOver50ms': results['framesOver50ms'],
    'firstFrameMs': results['firstFrameMs'],
    'scmMeanUs': results['timings']?['servicePoll']?['meanUs'],
    'scmMaxUs': results['timings']?['servicePoll']?['maxUs'],
    'roundTripMeanUs': results['timings']?['pollRoundTrip']?['meanUs'],
    'closeUs': results['timings']?['offlineClose']?['meanUs'],
    'nativeUs': results['timings']?['nativeDisposals']?['meanUs'],
  };
}

void save(Directory output, List<Report> rows) {
  final summary = File.fromUri(output.uri.resolve('resumen.csv'));
  // Only known labels and numeric values are eligible for CSV export.
  String cell(Object? value) {
    if (value is int) return value.toString();
    if (value is String &&
        RegExp(r'^[A-Za-z0-9][A-Za-z0-9.-]*$').hasMatch(value)) {
      return value;
    }
    return '';
  }

  summary.writeAsStringSync(
    [
      rows.first.keys.join(','),
      for (final row in rows) row.values.map(cell).join(','),
      '',
    ].join('\r\n'),
    flush: true,
  );
}

Future<int> compare(Directory root, {required bool simulated}) async {
  final output = Directory.fromUri(
    root.uri.resolve(
      'resultados-${simulated ? "simulacion" : "vanguard"}-${DateTime.now().millisecondsSinceEpoch}/',
    ),
  )..createSync();
  final rows = <Report>[];
  stdout.writeln(
    simulated
        ? 'Simulacion de compatibilidad. No demuestra que Vanguard este activo.'
        : 'Prueba local de Sameeri. Se comprobara que el controlador vgk siga activo.',
  );
  stdout.writeln(
    'Se abriran hasta seis ventanas, una a la vez. Dejalas visibles.',
  );
  stdout.writeln('Resultados en ${output.path}');
  for (final round in [1, 2]) {
    for (final channel in round == 1 ? candidates : candidates.reversed) {
      stdout.writeln('Ronda $round  $channel');
      final row = await runCase(
        root,
        output,
        channel,
        round,
        simulated: simulated,
      );
      rows.add(row);
      save(output, rows);
      stdout.writeln(jsonEncode(row));
      if (const {
        'wrong-version',
        'invalid',
        'launch-error',
      }.contains(row['result'])) {
        stdout.writeln(
          'No se pudo validar el paquete. Extrae juntos los archivos de una misma descarga.',
        );
        return 1;
      }
      if (row['result'] == 'unconfirmed') {
        stdout.writeln(
          'No se pudo confirmar vgk activo durante toda la prueba. Comparacion pendiente.',
        );
        return 2;
      }
    }
  }
  final ok = rows.every((row) => row['result'] == 'passed');
  stdout.writeln(
    ok
        ? 'Las seis ejecuciones terminaron.'
        : 'Hubo pruebas incompletas. Consulta resumen.csv.',
  );
  return ok ? 0 : 1;
}

Future<void> main(List<String> args) async {
  final simulated = args.contains('--simulate');
  try {
    if (args.contains('--revision')) {
      stdout.writeln(source);
      return;
    }
    if (!Platform.isWindows || source == 'development') {
      throw StateError('Windows build required');
    }
    exitCode = await compare(
      File(Platform.resolvedExecutable).parent,
      simulated: simulated,
    );
  } catch (_) {
    stderr.writeln(
      'No se pudo completar la prueba. Extrae el ZIP completo en una carpeta con permiso de escritura.',
    );
    exitCode = 1;
  }
  if (!args.contains('--batch') && stdin.hasTerminal) {
    stdout.writeln('Pulsa Intro para cerrar.');
    stdin.readLineSync();
  }
}
