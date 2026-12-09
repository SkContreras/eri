import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/anime_lists_mapping.dart';
void main(){
  const xml='''<anime-list>
    <anime anidbid="11" tvdbid="2" defaulttvdbseason="7" episodeoffset="90" tmdbtv="100" tmdbseason="2" tmdboffset="12">
      <mapping-list>
        <mapping anidbseason="1" tmdbseason="3" start="10" end="12" offset="-9"/>
        <mapping anidbseason="1" tmdbseason="2">;1-13+14;2-15;3-15;4-0;</mapping>
        <mapping anidbseason="0" tmdbseason="0">;1-4;</mapping>
        <mapping anidbseason="1" tvdbseason="9">;5-44;</mapping>
      </mapping-list>
    </anime>
    <anime anidbid="12" tmdbid="999" defaulttvdbseason="1" tvdbid="9"/>
  </anime-list>''';
  test('explicit mapping wins over range and default; TVDB is never substituted',(){
    final rows=AnimeListsMapping.parse(xml),entry=rows[11]!;
    expect(rows.length,1);
    expect(entry.targets(1,1),[(season:2,episode:13),(season:2,episode:14)]);
    expect(entry.targets(1,2),entry.targets(1,3));
    expect(entry.targets(1,4),isEmpty);
    expect(entry.targets(1,5),[(season:2,episode:17)]);
    expect(entry.targets(1,10),[(season:3,episode:1)]);
    expect(entry.targets(0,1),[(season:0,episode:4)]);
    expect(entry.targets(0,2),isEmpty);
    expect(AnimeListsMapping.decode(entry.toJson())?.targets(1,1),entry.targets(1,1));
  });
  test('bad XML and external entities are rejected',(){
    expect(()=>AnimeListsMapping.parse('<!DOCTYPE x [<!ENTITY e SYSTEM "file:///etc/passwd">]><anime-list/>'),throwsFormatException);
    expect(()=>AnimeListsMapping.parse('<anime-list><anime anidbid="1" tvdbid="3"/></anime-list>'),throwsFormatException);
  });
  test('conflicting explicit duplicate does not fall back to default',(){
    final entry=AnimeListsMapping.parse('''<anime-list><anime anidbid="1" tmdbtv="2" tmdbseason="1">
      <mapping-list><mapping anidbseason="1" tmdbseason="1">;1-2;</mapping>
      <mapping anidbseason="1" tmdbseason="1">;1-3;</mapping></mapping-list></anime></anime-list>''')[1]!;
    expect(entry.targets(1,1),isEmpty);
    expect(entry.targets(1,2),[(season:1,episode:2)]);
  });
}
