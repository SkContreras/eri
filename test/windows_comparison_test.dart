import 'package:flutter_test/flutter_test.dart';

import '../tools/windows_graphics/compare.dart' as launcher;
import '../tools/windows_graphics/revision.dart';

void main() {
  Map<String, dynamic> report({required bool simulated}) => {
    'schema': 1,
    'channel': 'estable',
    'commit': source,
    'mode': simulated ? 'simulated' : 'live',
    'status': 'passed',
    'stage': 'finish',
    'driverRunningAtChecks': !simulated,
    'samePolicyThroughout': true,
    'services': [
      for (final phase in ['preflight', 'images', 'player', 'finish'])
        {'stage': phase, 'vgk': simulated ? 'absent' : 'running'},
    ],
    'errors': 0,
    'preloads': 0,
    'paletteReadbacks': 0,
    'decoded': 30,
    'videoMs': 1600,
    'hwdec': 'no',
    'frames': 160,
    'timings': {
      for (final op in [
        'servicePoll',
        'pollRoundTrip',
        'offlineClose',
        'playbackShutdown',
        'nativeDisposals',
      ])
        op: {'count': 1, 'failed': 0},
    },
  };

  test('the launcher rejects mixing builds and exits on missing vgk', () {
    final missing = report(simulated: false)
      ..['status'] = 'unconfirmed'
      ..['stage'] = 'preflight'
      ..['driverRunningAtChecks'] = false
      ..['services'] = [
        {'stage': 'preflight', 'vgk': 'absent', 'vgc': 'absent'},
      ];
    expect(
      launcher.verdict(missing, 'estable', simulated: false),
      'unconfirmed',
    );
    missing['commit'] = 'another build';
    expect(
      launcher.verdict(missing, 'estable', simulated: false),
      'wrong-version',
    );
  });

  test('a simulation cannot be counted as a Vanguard run', () {
    final sample = report(simulated: true);
    expect(launcher.verdict(sample, 'estable', simulated: true), 'passed');
    expect(launcher.verdict(sample, 'estable', simulated: false), 'invalid');
    sample['mode'] = 'live';
    expect(
      launcher.verdict(sample, 'estable', simulated: false),
      'unconfirmed',
    );
    sample['driverRunningAtChecks'] = true;
    expect(
      launcher.verdict(sample, 'estable', simulated: false),
      'unconfirmed',
    );
  });

  test('service transitions or incomplete readings invalidate a live run', () {
    final sample = report(simulated: false);
    expect(launcher.verdict(sample, 'estable', simulated: false), 'passed');
    sample['samePolicyThroughout'] = false;
    expect(
      launcher.verdict(sample, 'estable', simulated: false),
      'unconfirmed',
    );
    sample['samePolicyThroughout'] = true;
    sample['services'] = [
      {'vgk': 'running'},
    ];
    expect(
      launcher.verdict(sample, 'estable', simulated: false),
      'unconfirmed',
    );
  });

  test(
    'missing playback, an unfinished close or mismatched build cannot pass',
    () {
      final sample = report(simulated: false);
      expect(
        launcher.verdict(sample, 'experimental', simulated: false),
        'invalid',
      );
      sample['videoMs'] = 0;
      expect(
        launcher.verdict(sample, 'estable', simulated: false),
        'incomplete',
      );
      sample['videoMs'] = 1600;
      sample['timings'] = <String, Object>{};
      expect(
        launcher.verdict(sample, 'estable', simulated: false),
        'incomplete',
      );
    },
  );
}
