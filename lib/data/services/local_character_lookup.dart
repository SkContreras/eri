import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:jiruhub/data/services/anime_character_lookup.dart';
import 'package:jiruhub/data/services/anime_scene_lookup.dart';
import 'package:jiruhub/data/services/character_model_store.dart';
import 'package:path/path.dart' as p;

/// Linux builds with the packaged CPU worker can function entirely offline.
/// The classifier runs once per distinct request, never on paste or page load.
class LocalCharacterLookup {
  LocalCharacterLookup(this.worker, this.store);

  static LocalCharacterLookup? available() {
    if (!Platform.isLinux) return null;
    final worker = File(
      p.join(p.dirname(Platform.resolvedExecutable), 'lib', 'eri_character'),
    );
    if (!worker.existsSync()) return null;
    final env = Platform.environment;
    final data = env['XDG_DATA_HOME'];
    final home = env['HOME'];
    final root = data != null && p.isAbsolute(data)
        ? data
        : home != null && p.isAbsolute(home)
        ? p.join(home, '.local', 'share')
        : null;
    if (root == null) return null;
    return LocalCharacterLookup(
      worker,
      CharacterModelStore(
        Directory(p.join(root, 'sameeri-models', 'camie-v2')),
      ),
    );
  }

  static const _labelCount = 70527;
  static const _maxOutput = _labelCount * Float32List.bytesPerElement;
  final File worker;
  final CharacterModelStore store;
  final _results = CharacterResultCache();
  Process? _process;
  bool _closed = false;

  bool get installed => store.installed;

  Future<void> install(CancelToken token, void Function(int, int) progress) =>
      store.install(token, progress);

  Future<void> remove() async {
    _results.clear();
    await store.remove();
  }

  void close() {
    _closed = true;
    _results.clear();
    _process?.kill(ProcessSignal.sigkill);
  }

  Future<List<CharacterMatch>> search(Uint8List png, CancelToken token) =>
      _results.lookup(png, token, () async {
        if (_closed) throw const SceneLookupFailure('cancelled');
        if (!installed) throw const SceneLookupFailure('modelIntegrity');
        try {
          final scores = await _infer(png, token);
          checkSceneCancellation(token);
          final hits = await _readLabels(store.labels.path, scores);
          checkSceneCancellation(token);
          return hits;
        } on SceneLookupFailure {
          rethrow;
        } catch (_) {
          checkSceneCancellation(token);
          throw const SceneLookupFailure('localUnavailable');
        }
      });

  Future<Uint8List> _infer(Uint8List png, CancelToken token) async {
    final process = await Process.start(
      worker.path,
      [store.model.path],
      includeParentEnvironment: false,
      environment: const {'OMP_NUM_THREADS': '2'},
    );
    _process = process;
    void stop() {
      if (identical(_process, process)) process.kill(ProcessSignal.sigkill);
    }

    var timedOut = false;
    final deadline = Timer(const Duration(seconds: 55), () {
      timedOut = true;
      stop();
    });
    unawaited(token.whenCancel.then((_) => stop()));
    final output = BytesBuilder(copy: false);
    Future<void> readScores() async {
      await for (final chunk in process.stdout) {
        if (output.length + chunk.length > _maxOutput) {
          stop();
          throw const SceneLookupFailure('localUnavailable');
        }
        output.add(chunk);
      }
    }

    Future<void> writeFrame() async {
      try {
        if (!_closed && !token.isCancelled) process.stdin.add(png);
        await process.stdin.close();
      } on IOException {
        // Handle an early exit using its code, e.g. a cancelled inference.
      }
    }

    try {
      if (_closed || token.isCancelled) stop();
      await Future.wait<void>([
        readScores(),
        process.stderr.drain<void>(),
        writeFrame(),
      ]);
      final status = await process.exitCode;
      _process = null;
      checkSceneCancellation(token);
      if (_closed) throw const SceneLookupFailure('cancelled');
      if (timedOut) throw const SceneLookupFailure('localTimeout');
      if (status == 2) throw const SceneLookupFailure('invalidImage');
      if (status == 3) throw const SceneLookupFailure('modelIntegrity');
      if (status != 0 || output.length != _maxOutput) {
        throw const SceneLookupFailure('localUnavailable');
      }
      return output.takeBytes();
    } finally {
      deadline.cancel();
      stop();
      _process = null;
    }
  }

  static Future<List<CharacterMatch>> _readLabels(String path, Uint8List raw) =>
      Isolate.run(() {
        final bytes = File(path).readAsBytesSync();
        if (bytes.length != CharacterModelStore.camie.last.bytes ||
            sha256.convert(bytes).toString() !=
                CharacterModelStore.camie.last.digest) {
          throw const SceneLookupFailure('modelIntegrity');
        }
        final labels = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
        final scores = Float32List.view(
          raw.buffer,
          raw.offsetInBytes,
          _labelCount,
        );
        return rank(labels, scores);
      });

  /// Camie emits independent multi-label scores. They are neither calibrated
  /// confidence percentages nor evidence that a second character is present.
  /// Only expose the best character (4) and plausible work (3). A work can
  /// still be useful if no face is recognized; never derive an episode.
  static List<CharacterMatch> rank(
    Map<String, dynamic> labels,
    Float32List scores,
  ) {
    var who = '', what = '';
    double first = 0, second = 0, work = 0, otherWork = 0;
    for (var i = 0; i < scores.length; i++) {
      final score = scores[i];
      if (!score.isFinite || score < .55 || score > 1) continue;
      final row = labels['$i'];
      if (row is! List || row.length < 2 || row[0] is! String) continue;
      final tag = row[0] as String;
      if (tag.isEmpty ||
          tag.length > 180 ||
          tag.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
        continue;
      }
      if (row[1] == 4) {
        if (score > first) {
          second = first;
          first = score;
          who = tag;
        } else if (score > second) {
          second = score;
        }
      } else if (row[1] == 3 && !_nonTitles.contains(tag)) {
        if (score > work) {
          otherWork = work;
          work = score;
          what = tag;
        } else if (score > otherWork) {
          otherWork = score;
        }
      }
    }
    if (first < .70) who = '';
    if (work < .72 || work - otherWork < .04) what = '';
    if (who.isEmpty && what.isEmpty) return const [];
    return [
      CharacterMatch(
        character: _display(who),
        work: _display(what),
        uncertain:
            who.isEmpty ||
            first < .86 ||
            first - second < .08 ||
            what.isEmpty ||
            work < .85 ||
            work - otherWork < .08,
      ),
    ];
  }

  static const _nonTitles = {
    'original',
    'twitter',
    'x_(company)',
    'facebook',
    'youtube',
    'instagram',
    'tiktok',
    'pixiv',
    'microsoft_windows',
    'discord',
    'google',
    'patreon',
    'apple_inc.',
    'reddit',
    'twitch',
    'android',
    'line_(app)',
    'tumblr',
  };

  static String _display(String tag) {
    const particles = {
      'no',
      'wa',
      'to',
      'ni',
      'o',
      'de',
      'ga',
      'wo',
      'of',
      'the',
      'and',
    };
    final words = tag.split('_').where((s) => s.isNotEmpty);
    return [
      for (final (i, word) in words.indexed)
        if (i > 0 && particles.contains(word))
          word
        else
          word.replaceFirstMapped(RegExp('[a-z]'), (m) => m[0]!.toUpperCase()),
    ].join(' ');
  }
}
