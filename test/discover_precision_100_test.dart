import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/views/pages/search/catalog_results.dart';
import 'discover_identity_test.dart' show source;

// Hand-labelled fixture. Each row has two listings of one work. Only the
// first block supplies a simulated public alias record. No network or real IDs.
const fixture = '''
Shingeki no Kyojin|Attack on Titan
Kimetsu no Yaiba|Demon Slayer
Boku no Hero Academia|My Hero Academia
Hagane no Renkinjutsushi|Fullmetal Alchemist
Sousou no Frieren|Frieren: Beyond Journey's End
Kusuriya no Hitorigoto|The Apothecary Diaries
Kimi no Na wa.|Your Name
Tenki no Ko|Weathering with You
Koe no Katachi|A Silent Voice
Sen to Chihiro no Kamikakushi|Spirited Away
Tonari no Totoro|My Neighbor Totoro
Mononoke Hime|Princess Mononoke
Howl no Ugoku Shiro|Howl's Moving Castle
Kaguya-sama wa Kokurasetai|Kaguya-sama: Love Is War
Kiseijuu|Parasyte
Shokugeki no Souma|Food Wars!
Yakusoku no Neverland|The Promised Neverland
Hataraku Saibou|Cells at Work!
Yuru Camp|Laid-Back Camp
Sora yori mo Tooi Basho|A Place Further Than the Universe
Ousama Ranking|Ranking of Kings
Kage no Jitsuryokusha ni Naritakute!|The Eminence in Shadow
Boku dake ga Inai Machi|Erased
Dungeon Meshi|Delicious in Dungeon
Kaijuu 8-gou|Kaiju No. 8
Mushoku Tensei: Isekai Ittara Honki Dasu|Mushoku Tensei - Isekai Ittara Honki Dasu
Re:Zero kara Hajimeru Isekai Seikatsu|Re Zero kara Hajimeru Isekai Seikatsu
Steins;Gate|Steins Gate
Fate/Zero|Fate Zero
Hunter x Hunter|Hunter × Hunter
Mob Psycho 100|Ｍｏｂ Ｐｓｙｃｈｏ １００
One-Punch Man|One Punch Man
Bungo Stray Dogs|Bungō Stray Dogs
Tokyo Ghoul|Tōkyō Ghoul
Haikyuu!!|Haikyuu
K-On!|K On!
D.Gray-man|D Gray Man
Dr. Stone|Dr Stone
JoJo’s Bizarre Adventure|JoJo's Bizarre Adventure
Spy x Family|SPY×FAMILY
Yu-Gi-Oh!|Yu Gi Oh!
Toradora!|Toradora
Baccano!|Baccano
Durarara!!|Durarara
Gurren Lagann|Ｇｕｒｒｅｎ Lagann
FLCL|ＦＬＣＬ
Space Dandy|Space   Dandy
Cowboy Bebop|COWBOY BEBOP
Psycho-Pass|Psycho Pass
Pokémon|Pokemon
Jujutsu Kaisen Season 2|Jujutsu Kaisen 2nd Season
Vinland Saga Season 2|Vinland Saga Temporada 2
Blue Lock Season 2|Blue Lock S02
Made in Abyss Season 2|Made in Abyss 2ª Temporada
Overlord Season 4|Overlord 4th Season
Kingdom Season 3|Kingdom S3
Fire Force Season 2|Fire Force 2nd Season
Log Horizon Season 2|Log Horizon Temporada 02
Noragami Season 2|Noragami S02
Black Butler Season 2|Black Butler 2nd Season
KonoSuba Season 3|KonoSuba 3ra Temporada
Beastars Season 2|Beastars Temporada 2
Kakegurui Season 2|Kakegurui S2
DanMachi Season 4|DanMachi 4th Season
Food Wars Season 3|Food Wars 3rd Season
Free! Season 2|Free! 2nd Season
The Seven Deadly Sins Season 2|The Seven Deadly Sins S02
Tokyo Revengers Season 2|Tokyo Revengers 2da Temporada
Golden Kamuy Season 3|Golden Kamuy 3rd Season
Classroom of the Elite Season 2|Classroom of the Elite S02
The Rising of the Shield Hero Season 3|The Rising of the Shield Hero Temporada 3
Oshi no Ko Season 2|Oshi no Ko 2nd Season
Solo Leveling Season 2|Solo Leveling S02
To Your Eternity Season 2|To Your Eternity Temporada 2
The Ancient Magus' Bride Season 2|The Ancient Magus' Bride 2nd Season
Naruto|Naruto
Bleach|Bleach
One Piece|One Piece
Dragon Ball|Dragon Ball
Death Note|Death Note
Code Geass|Code Geass
Neon Genesis Evangelion|Neon Genesis Evangelion
Samurai Champloo|Samurai Champloo
Monster|Monster
Nana|Nana
Akira|Akira
Perfect Blue|Perfect Blue
Paprika|Paprika
Redline|Redline
Violet Evergarden|Violet Evergarden
Angel Beats!|Angel Beats!
Clannad|Clannad
Fruits Basket|Fruits Basket
Inuyasha|Inuyasha
Trigun|Trigun
Sword Art Online|Sword Art Online
Fairy Tail|Fairy Tail
Black Clover|Black Clover
Chainsaw Man|Chainsaw Man
Dandadan|Dandadan
''';

void main() {
  test('100 works: compare display grouping with independent labels', () {
    final pairs = fixture.trim().split('\n').map((s) => s.split('|')).toList();
    expect(pairs.length, 100);
    expect(pairs.map((p) => p.first).toSet(), hasLength(100));
    final media = [
      for (var i = 0; i < 25; i++)
        {'id': i + 1, 'isAdult': false, 'title': {'romaji': pairs[i][0], 'english': pairs[i][1]}},
    ];
    final inputs = [
      for (var k = 0; k < 6; k++)
        source('provider$k', [
          for (var i = 0; i < pairs.length; i++)
            ExtensionListItem(url: '/$i/$k', title: k < 2 ? pairs[i][k] :
              '${pairs[i][0]} ${const ["Season 9", "Movie", "OVA", "Special"][k-2]}'),
        ]),
    ];
    for (final reverse in [false, true]) {
      final catalog = CatalogResults(reverse ? inputs.reversed.toList() : inputs, '', cachedMedia: media);
      final groups = CatalogProjection(catalog.titles).groups;
      final byUrl = {for (final g in groups) for (final m in g.matches) m.item.url: g};
      expect(byUrl.length, 600);
      final hits = List.filled(4, 0);
      final misses = <int>[];
      for (var i = 0; i < 100; i++) {
        if (byUrl['/$i/0'] == byUrl['/$i/1']) {
          hits[i ~/ 25]++;
        } else {
          misses.add(i + 1);
        }
      }
      final tp = 100 - misses.length;
      final fp = groups.fold<int>(0, (n,g) => n + g.matches.length * (g.matches.length - 1) ~/ 2) - tp;
      print('ERI100 reverse=$reverse TP=$tp FP=$fp FN=${misses.length} blocks=$hits missing=$misses');
      expect(fp, 0);
    }
  });
}
