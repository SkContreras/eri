import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:path/path.dart' as p;
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'official_anime_structure.dart';

// Signed TMDB IDs keep movie and TV namespaces separate. Only numeric facts
// are stored. Selected examples checked against Fribb/anime-lists,
// anime-list-full.json blob daea4f909d4657dfc4ee97ffacb55cc0cef63774.
typedef CrossIds = ({int mal, int anidb, int tmdb});

abstract final class DetailCrosswalk {
  static const _seed = <int, CrossIds>{
    1: (mal: 1, anidb: 23, tmdb: 30991),
    6: (mal: 6, anidb: 53, tmdb: 26453),
    7: (mal: 7, anidb: 96, tmdb: 1098),
    15: (mal: 15, anidb: 2441, tmdb: 31736),
    16: (mal: 16, anidb: 2835, tmdb: 35415),
    18: (mal: 18, anidb: 1724, tmdb: 40424),
    19: (mal: 19, anidb: 1539, tmdb: 30981),
    20: (mal: 20, anidb: 239, tmdb: 46260),
    21: (mal: 21, anidb: 69, tmdb: 37854),
    22: (mal: 22, anidb: 56, tmdb: 27845),
    24: (mal: 24, anidb: 2165, tmdb: 31665),
    26: (mal: 26, anidb: 673, tmdb: 8838),
    28: (mal: 28, anidb: 2429, tmdb: 46350),
    30: (mal: 30, anidb: 22, tmdb: 890),
    33: (mal: 33, anidb: 98, tmdb: 35935),
    45: (mal: 45, anidb: 90, tmdb: 28136),
    47: (mal: 47, anidb: 28, tmdb: -149),
    48: (mal: 48, anidb: 24, tmdb: 8864),
    50: (mal: 50, anidb: 2533, tmdb: 912),
    53: (mal: 53, anidb: 74, tmdb: 42567),
    57: (mal: 57, anidb: 2320, tmdb: 43288),
    59: (mal: 59, anidb: 12, tmdb: 37527),
    60: (mal: 60, anidb: 1052, tmdb: 34061),
    61: (mal: 61, anidb: 621, tmdb: 25676),
    62: (mal: 62, anidb: 837, tmdb: 26444),
    64: (mal: 64, anidb: 2386, tmdb: 42828),
    65: (mal: 65, anidb: 3169, tmdb: 42828),
    66: (mal: 66, anidb: 106, tmdb: 12143),
    67: (mal: 67, anidb: 2436, tmdb: 9410),
    68: (mal: 68, anidb: 3321, tmdb: 34065),
    69: (mal: 69, anidb: 2392, tmdb: 34676),
    71: (mal: 71, anidb: 17, tmdb: 39379),
    72: (mal: 72, anidb: 959, tmdb: 39379),
    73: (mal: 73, anidb: 2710, tmdb: 39379),
    74: (mal: 74, anidb: 2435, tmdb: 23375),
    77: (mal: 77, anidb: 3440, tmdb: 19836),
    79: (mal: 79, anidb: 2844, tmdb: 36877),
    80: (mal: 80, anidb: 715, tmdb: 21731),
    85: (mal: 85, anidb: 718, tmdb: 13674),
    86: (mal: 86, anidb: 719, tmdb: 5660),
    89: (mal: 89, anidb: 721, tmdb: 25797),
    90: (mal: 90, anidb: 229, tmdb: 21730),
    92: (mal: 92, anidb: 755, tmdb: 25504),
    93: (mal: 93, anidb: 252, tmdb: 20111),
    94: (mal: 94, anidb: 2186, tmdb: 20111),
    95: (mal: 95, anidb: 916, tmdb: 37546),
    96: (mal: 96, anidb: 915, tmdb: 30093),
    97: (mal: 97, anidb: 581, tmdb: 31679),
    98: (mal: 98, anidb: 1554, tmdb: 12599),
    99: (mal: 99, anidb: 3216, tmdb: 42716),
    100: (mal: 100, anidb: 439, tmdb: 42930),
    101: (mal: 101, anidb: 2002, tmdb: 26201),
    110: (mal: 110, anidb: 434, tmdb: 25080),
    111: (mal: 111, anidb: 3529, tmdb: 34159),
    112: (mal: 112, anidb: 1314, tmdb: 34716),
    113: (mal: 113, anidb: 630, tmdb: 34767),
    114: (mal: 114, anidb: 1099, tmdb: 12260),
    116: (mal: 116, anidb: 556, tmdb: 22098),
    119: (mal: 119, anidb: 2372, tmdb: 25917),
    120: (mal: 120, anidb: 34, tmdb: 36941),
    121: (mal: 121, anidb: 979, tmdb: 37863),
    123: (mal: 123, anidb: 87, tmdb: 23374),
    125: (mal: 125, anidb: 2162, tmdb: 34826),
    129: (mal: 129, anidb: 488, tmdb: 34660),
    130: (mal: 130, anidb: 1081, tmdb: 34660),
    131: (mal: 131, anidb: 1594, tmdb: 34660),
    134: (mal: 134, anidb: 1002, tmdb: 31731),
    136: (mal: 136, anidb: 132, tmdb: 45952),
    146: (mal: 146, anidb: 1431, tmdb: 34148),
    147: (mal: 147, anidb: 896, tmdb: 42855),
    150: (mal: 150, anidb: 3186, tmdb: 19849),
    153: (mal: 153, anidb: 26, tmdb: 42729),
    157: (mal: 157, anidb: 2605, tmdb: 8859),
    164: (mal: 164, anidb: 7, tmdb: -128),
    165: (mal: 165, anidb: 14, tmdb: 13375),
    166: (mal: 166, anidb: 1542, tmdb: 5863),
    169: (mal: 169, anidb: 1015, tmdb: 13915),
    170: (mal: 170, anidb: 590, tmdb: 42573),
    173: (mal: 173, anidb: 2182, tmdb: 34713),
    177: (mal: 177, anidb: 2733, tmdb: 37565),
    178: (mal: 178, anidb: 710, tmdb: 38061),
    182: (mal: 182, anidb: 184, tmdb: 8779),
    184: (mal: 184, anidb: 2724, tmdb: 34066),
    185: (mal: 185, anidb: 135, tmdb: 40424),
    189: (mal: 189, anidb: 35, tmdb: 30992),
    199: (mal: 199, anidb: 112, tmdb: -129),
    202: (mal: 202, anidb: 449, tmdb: 34801),
    205: (mal: 205, anidb: 1543, tmdb: 1063),
    226: (mal: 226, anidb: 1544, tmdb: 42671),
    235: (mal: 235, anidb: 266, tmdb: 30983),
    237: (mal: 237, anidb: 2826, tmdb: 889),
    245: (mal: 245, anidb: 191, tmdb: 43017),
    249: (mal: 249, anidb: 144, tmdb: 35610),
    263: (mal: 263, anidb: 129, tmdb: 42705),
    269: (mal: 269, anidb: 2369, tmdb: 30984),
    270: (mal: 270, anidb: 32, tmdb: 16830),
    275: (mal: 275, anidb: 1762, tmdb: 44530),
    290: (mal: 290, anidb: 1, tmdb: 26209),
    317: (mal: 317, anidb: 1208, tmdb: -647),
    339: (mal: 339, anidb: 99, tmdb: 1087),
    355: (mal: 355, anidb: 3408, tmdb: 22634),
    356: (mal: 356, anidb: 3348, tmdb: 37858),
    400: (mal: 400, anidb: 171, tmdb: 35106),
    431: (mal: 431, anidb: 1218, tmdb: -4935),
    437: (mal: 437, anidb: 154, tmdb: -10494),
    457: (mal: 457, anidb: 3433, tmdb: 26867),
    482: (mal: 482, anidb: 2766, tmdb: 12536),
    511: (mal: 511, anidb: 3381, tmdb: 43290),
    523: (mal: 523, anidb: 303, tmdb: -8392),
    527: (mal: 527, anidb: 230, tmdb: 60572),
    530: (mal: 530, anidb: 235, tmdb: 3570),
    578: (mal: 578, anidb: 332, tmdb: -12477),
    610: (mal: 610, anidb: 836, tmdb: 35129),
    853: (mal: 853, anidb: 4148, tmdb: 1043),
    877: (mal: 877, anidb: 4143, tmdb: 56568),
    889: (mal: 889, anidb: 3395, tmdb: 12598),
    918: (mal: 918, anidb: 3468, tmdb: 57041),
    934: (mal: 934, anidb: 3574, tmdb: 25760),
    1535: (mal: 1535, anidb: 4563, tmdb: 13916),
    1575: (mal: 1575, anidb: 4521, tmdb: 31724),
    1604: (mal: 1604, anidb: 4747, tmdb: 45857),
    1735: (mal: 1735, anidb: 4880, tmdb: 31910),
    1887: (mal: 1887, anidb: 4777, tmdb: 42500),
    2001: (mal: 2001, anidb: 4575, tmdb: 21729),
    2025: (mal: 2025, anidb: 4906, tmdb: 31718),
    2167: (mal: 2167, anidb: 5101, tmdb: 24835),
    2251: (mal: 2251, anidb: 4897, tmdb: 34121),
    2966: (mal: 2966, anidb: 5406, tmdb: 26707),
    3588: (mal: 3588, anidb: 5610, tmdb: 37305),
    4224: (mal: 4224, anidb: 5909, tmdb: 42916),
    4654: (mal: 4654, anidb: 5975, tmdb: 30980),
    4898: (mal: 4898, anidb: 6048, tmdb: 50712),
    5081: (mal: 5081, anidb: 6327, tmdb: 46195),
    5114: (mal: 5114, anidb: 6107, tmdb: 31911),
    5681: (mal: 5681, anidb: 6249, tmdb: -28874),
    6213: (mal: 6213, anidb: 6460, tmdb: 30977),
    6547: (mal: 6547, anidb: 6564, tmdb: 42942),
    6702: (mal: 6702, anidb: 6662, tmdb: 46261),
    6746: (mal: 6746, anidb: 6671, tmdb: 42410),
    7054: (mal: 7054, anidb: 7008, tmdb: 65648),
    8074: (mal: 8074, anidb: 7382, tmdb: 56998),
    8769: (mal: 8769, anidb: 7525, tmdb: 56353),
    9253: (mal: 9253, anidb: 7729, tmdb: 42509),
    9756: (mal: 9756, anidb: 8069, tmdb: 39218),
    9919: (mal: 9919, anidb: 8148, tmdb: 38464),
    9989: (mal: 9989, anidb: 8181, tmdb: 39434),
    10087: (mal: 10087, anidb: 8160, tmdb: 45845),
    10165: (mal: 10165, anidb: 8168, tmdb: 44684),
    10408: (mal: 10408, anidb: 8289, tmdb: -92321),
    11061: (mal: 11061, anidb: 8550, tmdb: 46298),
    11757: (mal: 11757, anidb: 8692, tmdb: 45782),
    13601: (mal: 13601, anidb: 9127, tmdb: 43865),
    14719: (mal: 14719, anidb: 9304, tmdb: 45790),
    16498: (mal: 16498, anidb: 9541, tmdb: 1429),
    18679: (mal: 18679, anidb: 9875, tmdb: 60728),
    19815: (mal: 19815, anidb: 9998, tmdb: 60808),
    20583: (mal: 23309, anidb: 10357, tmdb: 69607),
    20605: (mal: 22319, anidb: 10401, tmdb: 61374),
    20665: (mal: 23273, anidb: 10539, tmdb: 61663),
    20958: (mal: 25777, anidb: 10944, tmdb: 1429),
    21034: (mal: 29787, anidb: 11049, tmdb: 60843),
    21196: (mal: 28623, anidb: 10951, tmdb: 65945),
    21202: (mal: 30831, anidb: 11261, tmdb: 65844),
    21355: (mal: 31240, anidb: 11370, tmdb: 65942),
    21459: (mal: 31964, anidb: 11739, tmdb: 65930),
    21519: (mal: 32281, anidb: 11829, tmdb: -372058),
    21613: (mal: 32615, anidb: 11905, tmdb: 69346),
    21858: (mal: 33489, anidb: 12235, tmdb: 69293),
    97766: (mal: 34280, anidb: 12494, tmdb: 72426),
    97940: (mal: 34572, anidb: 12665, tmdb: 73223),
    98249: (mal: 34792, anidb: 12738, tmdb: -436120),
    98478: (mal: 35180, anidb: 12994, tmdb: 65336),
    99426: (mal: 35839, anidb: 13257, tmdb: 76059),
    100166: (mal: 36456, anidb: 13485, tmdb: 65930),
    100922: (mal: 37105, anidb: 13734, tmdb: 79166),
    101280: (mal: 37430, anidb: 13871, tmdb: 82684),
    101759: (mal: 37779, anidb: 14051, tmdb: 83097),
    101921: (mal: 37999, anidb: 14111, tmdb: 83121),
    101922: (mal: 38000, anidb: 14107, tmdb: 85937),
    102883: (mal: 37991, anidb: 14173, tmdb: 45790),
    103572: (mal: 38101, anidb: 14247, tmdb: 84669),
    105333: (mal: 38691, anidb: 14491, tmdb: 86031),
    107490: (mal: 39071, anidb: 14630, tmdb: 88806),
    110277: (mal: 40028, anidb: 14977, tmdb: 1429),
    113415: (mal: 40748, anidb: 15275, tmdb: 95479),
    116589: (mal: 41457, anidb: 15441, tmdb: 100565),
    122052: (mal: 42544, anidb: 15656, tmdb: 106480),
    124194: (mal: 42938, anidb: 15738, tmdb: 85991),
    125367: (mal: 43608, anidb: 15806, tmdb: 83121),
    127230: (mal: 44511, anidb: 15914, tmdb: 114410),
    129874: (mal: 49926, anidb: 16803, tmdb: 85937),
    130003: (mal: 47917, anidb: 16063, tmdb: 119100),
    137822: (mal: 49596, anidb: 16519, tmdb: 131041),
    140960: (mal: 50265, anidb: 16947, tmdb: 120089),
    142329: (mal: 47778, anidb: 16054, tmdb: 85937),
    145139: (mal: 51019, anidb: 17198, tmdb: 85937),
    146065: (mal: 51179, anidb: 17236, tmdb: 94664),
    151807: (mal: 52299, anidb: 17495, tmdb: 127532),
    153518: (mal: 52701, anidb: 17564, tmdb: 207784),
    154587: (mal: 52991, anidb: 17617, tmdb: 209867),
    161645: (mal: 54492, anidb: 17870, tmdb: 220542),
    163134: (mal: 54857, anidb: 17947, tmdb: 65942),
    166610: (mal: 55813, anidb: 18088, tmdb: 204832),
    170942: (mal: 57181, anidb: 18278, tmdb: 207347),
    174043: (mal: 57944, anidb: 18451, tmdb: 244625),
    176496: (mal: 58567, anidb: 18576, tmdb: 127532),
  };
  static const source = 'https://github.com/Fribb/anime-lists';
  static File get _file =>
      File(p.join(JiruHubDirectory.getDirectory, 'detail-ids-v1.json'));
  static Future<Map<int, CrossIds>>? _loading;
  static String? _path;
  static Map<int, CrossIds> parse(Object? input) {
    if (input is! List || input.length > 150000)
      throw const FormatException('Invalid anime list');
    final result = <int, CrossIds>{}, conflicts = <int>{};
    for (final entry in input.whereType<Map<Object?, Object?>>()) {
      final a = entry['anilist_id'], m = entry['mal_id'], b = entry['anidb_id'];
      final tmdb = entry['themoviedb_id'], type = entry['type'];
      if (tmdb is! Map ||
          a is! int ||
          m is! int ||
          b is! int ||
          a <= 0 ||
          m <= 0 ||
          b <= 0)
        continue;
      final movie = type == 'MOVIE';
      if (!movie && type != 'TV' && type != 'ONA') continue;
      final raw = tmdb[movie ? 'movie' : 'tv'];
      final t = raw is List
          ? raw.length == 1
                ? raw.first
                : null
          : raw;
      if (t is! int || t <= 0 || t > 2147483647) continue;
      final ids = (mal: m, anidb: b, tmdb: movie ? -t : t);
      if (result.containsKey(a) && result[a] != ids) conflicts.add(a);
      result[a] = ids;
    }
    result.removeWhere((id, _) => conflicts.contains(id));
    if (result.isEmpty) throw const FormatException('No unique mappings');
    return result;
  }

  static Future<Map<int, CrossIds>> _read(String path) async {
    try {
      final f = File(path);
      if (!await f.exists() || await f.length() > 8 * 1024 * 1024)
        return const {};
      return await Isolate.run(() async {
        final rows = jsonDecode(await File(path).readAsString()) as List;
        return <int, CrossIds>{
          for (final r in rows.whereType<List<Object?>>())
            if (r.length == 4 &&
                r.every((n) => n is int) &&
                (r[0] as int) > 0 &&
                (r[1] as int) > 0 &&
                (r[2] as int) > 0 &&
                r[3] != 0)
              r[0] as int: (
                mal: r[1] as int,
                anidb: r[2] as int,
                tmdb: r[3] as int,
              ),
        };
      });
    } catch (_) {
      return const {};
    }
  }

  static Future<int> importFile(String path) async {
    final target = _file;
    final ids = await Isolate.run(() async {
      final file = File(path);
      if (await file.length() > 32 * 1024 * 1024)
        throw const FormatException('Limit exceeded');
      return parse(jsonDecode(await file.readAsString()));
    });
    await target.parent.create(recursive: true);
    final tmp = File('${target.path}.next');
    await tmp.writeAsString(
      jsonEncode([
        for (final e in ids.entries)
          [e.key, e.value.mal, e.value.anidb, e.value.tmdb],
      ]),
      flush: true,
    );
    await tmp.rename(target.path);
    _path = target.path;
    _loading = Future.value(ids);
    return ids.length;
  }

  static Future<void> remove() async {
    if (await _file.exists()) await _file.delete();
    _loading = null;
  }

  static Future<CrossIds?> lookup(OfficialInstallment row) async {
    CrossIds? ids;
    try {
      final path = _file.path;
      if (_path != path) {
        _path = path;
        _loading = null;
      }
      ids = (await (_loading ??= _read(path)))[row.id];
    } catch (_) {}
    ids ??= _seed[row.id];
    if (ids == null ||
        row.malId != ids.mal ||
        row.anidbId != null && row.anidbId != ids.anidb ||
        (ids.tmdb < 0 ? row.format != 'MOVIE' : !row.regular))
      return null;
    return ids;
  }
}
