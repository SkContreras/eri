import 'package:jiruhub/edition.dart';
import 'package:jiruhub/data/services/source_quality.dart';

/// Numeric, untrusted frame report. A fixed list avoids accepting URLs,
/// labels or executable actions from the page.
enum WebServer {
  byse('Byse'),
  omega('Omega'),
  mega('MEGA'),
  ok('OK'),
  epsilon('Epsilon'),
  abyss('Abyss'),
  burstCloud('BurstCloud'),
  mixDrop('MixDrop'),
  dsvPlay('DsvPlay'),
  hexLoad('HexLoad'),
  saveFiles('SaveFiles'),
  voe('VOE'),
  option1('#1'),
  option2('#2'),
  option3('#3'),
  option4('#4'),
  option5('#5'),
  option6('#6'),
  option7('#7'),
  option8('#8'),
  option9('#9');

  const WebServer(this.label);
  final String label;
  int get id => index + 1;

  // Numbered Anime-JL buttons are episode-specific, not stable identities.
  bool get named => index < option1.index;
}

/// Rank only controls published by the current episode. No speculative video
/// requests, and no sharing the identity of numbered buttons between shows.
class WebServerRanking {
  const WebServerRanking({this.mode = SourceMode.auto, this.read});

  final SourceMode mode;
  final SourceObservation Function(WebServer)? read;

  bool manualOnly(WebServer server) {
    if (server == WebServer.hexLoad) return true;
    if (server != WebServer.epsilon) return false;
    final row = read?.call(server);
    return row == null || row.successes <= row.runtimeFailures;
  }

  WebServer? preferred(
    String? host,
    Iterable<WebServer> offered, {
    bool startup = false,
  }) {
    if (startup && (mode == SourceMode.manual || mode == SourceMode.favorite)) {
      return null;
    }
    // Start with the first eligible player for a new, user-supplied site.
    // Subsequent choices use measured results, including the failure cooldown.
    final known = isStoreEdition ? null : switch (host) {
      'www.anime-jl.net' || 'anime-jl.net' => WebServer.burstCloud,
      'wvw.animed23.com' => WebServer.omega,
      'latanime.org' || 'www.latanime.org' => WebServer.mixDrop,
      _ => null,
    };
    final now = DateTime.now().millisecondsSinceEpoch;
    WebServer? best, untested, reserve, lowPriority, retry;
    final d23 = !isStoreEdition && host == 'wvw.animed23.com';
    var score = double.negativeInfinity;
    for (final server in offered) {
      if (manualOnly(server)) continue;
      final row = server.named ? read?.call(server) : null;
      if (row != null && row.failureStreak > 0) {
        final age = now - row.updatedAt;
        final wait = 60000 * (1 << (row.failureStreak - 1).clamp(0, 4));
        if (age >= 0 && age < wait) continue;
      }
      if (row == null || row.attempts == 0) {
        if (server == known && (!startup || mode != SourceMode.data)) {
          untested = server;
        } else if (d23 && server == WebServer.abyss && (!startup || mode != SourceMode.data)) {
          reserve = server;
        } else if (!startup || (isStoreEdition && mode == SourceMode.auto)) {
          if (server == WebServer.saveFiles || server == WebServer.dsvPlay) {
            lowPriority ??= server;
          } else {
            untested ??= server;
          }
        }
        continue;
      }
      // Prefer a working mirror over a high-resolution one that keeps failing.
      final stable = row.successes - row.runtimeFailures;
      if (stable <= 0 || stable * 2 < row.attempts) {
        if (!startup) retry ??= server;
        continue;
      }
      final value = SourceScore.evaluate(row).value(mode);
      if (value > score) {
        score = value;
        best = server;
      }
    }
    if (best != null) return best;
    if (untested == known && known != null) return known;
    return reserve ?? untested ?? lowPriority ?? retry;
  }
}
