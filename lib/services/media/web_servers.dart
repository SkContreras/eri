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

  WebServer? preferred(
    String? host,
    Iterable<WebServer> offered, {
    bool startup = false,
  }) {
    if (startup && (mode == SourceMode.manual || mode == SourceMode.favorite)) {
      return null;
    }
    final known = switch (host) {
      'www.anime-jl.net' || 'anime-jl.net' => WebServer.burstCloud,
      'wvw.animed23.com' => WebServer.omega,
      'latanime.org' || 'www.latanime.org' => WebServer.mixDrop,
      _ => null,
    };
    WebServer? best, untested;
    var score = double.negativeInfinity;
    for (final server in offered) {
      final row = server.named ? read?.call(server) : null;
      if (row == null || row.attempts == 0) {
        if (server == known && (!startup || mode != SourceMode.data)) {
          untested = server;
        } else if (!startup) {
          untested ??= server;
        }
        continue;
      }
      // Prefer a working mirror over a high-resolution one that keeps failing.
      final stable = row.successes - row.runtimeFailures;
      if (stable <= 0 || stable * 2 < row.attempts) continue;
      final value = SourceScore.evaluate(row).value(mode);
      if (value > score) {
        score = value;
        best = server;
      }
    }
    return best ?? untested;
  }
}
