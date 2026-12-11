import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/search_catalog_hint.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/models/extension.dart';

import 'discover_identity_test.dart' show source,anime;

void main(){
  test('search hint is scoped to release, exact destination and version',(){
    final row=ExtensionListItem(title:'Hoshi',url:'/a',episodeCount:12,releaseDate:'2024-04-03');
    final ext=source('A',[row]).runitme.extension;
    final hint=SearchCatalogHint(source:ext,item:row,releaseId:42);
    final detail=ExtensionDetail(title:'Estrella');
    final release=OfficialInstallment.decode({...anime(42),'format':'TV','status':'FINISHED'})!;
    expect(hint.applies(ext,'/a',detail),true);
    expect(hint.confirms(release,detail),true);
    expect(hint.applies(ext,'/b',detail),false);
    expect(hint.applies(ext,'/a',detail,knownIds:[43]),false);
    expect(hint.applies(source('B',[row]).runitme.extension,'/a',detail),false);
    expect(hint.applies(source('A',[row],adult:true).runitme.extension,'/a',detail),false);
    expect(hint.confirms(release,ExtensionDetail(title:'Different anime')),false);
    final other=OfficialInstallment.decode({...anime(43),'format':'TV','status':'FINISHED'})!;
    expect(hint.confirms(other,detail),false);
  });
}
