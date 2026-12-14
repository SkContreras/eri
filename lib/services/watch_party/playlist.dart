import 'dart:convert';

import 'package:jiruhub/data/services/episode_timeline.dart';
import 'package:jiruhub/models/extension.dart';

import 'protocol.dart';

/// Resolve from the user's own playlist. A physical list index is meaningful
/// only to that client. Ambiguous keys are never used for automatic changes.
class PartyPlaylist {
  PartyPlaylist({
    required String package,
    required String detail,
    required int group,
    required List<ExtensionEpisode> episodes,
    required Map<int, CanonicalEpisodeKey> canonical,
  }) {
    for (var i = 0; i < episodes.length; i++) {
      final c = canonical[i];
      final name = episodes[i].name.trim().toLowerCase();
      final key = c != null && c.releaseId > 0
          ? partyDigest(jsonEncode(['release', c.releaseId, c.number]))
          : partyDigest(jsonEncode(['source', package, detail, group, name]));
      _keys.add(key);
      if (_byKey.containsKey(key) || (c == null && name.isEmpty)) {
        _byKey[key] = null;
      } else {
        _byKey[key] = i;
      }
    }
  }
  final _keys = <String>[];
  final _byKey = <String, int?>{};
  int? resolve(String key) => _byKey[key];
  String? at(int i) {
    if (i < 0 || i >= _keys.length) return null;
    final id = _keys[i];
    return resolve(id) == i ? id : null;
  }
}
