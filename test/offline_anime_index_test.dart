import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/offline_anime_index.dart';
import 'package:path/path.dart' as p;

class _TrackedShard implements File {
  _TrackedShard(this.delegate, this.read);
  final File delegate;
  final Stream<List<int>> Function(File, int?, int?) read;
  @override
  String get path => delegate.path;
  @override
  Future<bool> exists() => delegate.exists();
  @override
  Future<int> length() => delegate.length();
  @override
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) =>
      delegate.open(mode: mode);
  @override
  Stream<List<int>> openRead([int? start, int? end]) => read(delegate, start, end);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Map<String,Object?> row(String title,List<String> aliases,int id,int mal,int year,int count)=> {
 'title':title,'synonyms':aliases,'type':'TV','status':'FINISHED','episodes':count,
 'animeSeason':{'year':year,'season':'SPRING'},
 'sources':['https://anilist.co/anime/$id','https://myanimelist.net/anime/$mal','https://anidb.net/anime/${mal+1000}'],
};
void main(){
  late Directory temp;
  late OfflineAnimeIndex index;
  setUp(()async{
    temp=await Directory.systemTemp.createTemp('sameeri-index-test');
    final file=File('${temp.path}/source.jsonl');
    await file.writeAsString([
      {'repository':OfflineAnimeIndex.repository,'lastUpdate':'2026-07-04','license':{
        'name':OfflineAnimeIndex.license,'url':'${OfflineAnimeIndex.repository}/blob/2026-27/LICENSE'}},
      row('Original',['English','日本語'],1,11,2021,12),
      row('Original Season 2',['English Season 2'],2,12,2023,24),
      row('Remake',['English'],3,13,2025,12),
    ].map(jsonEncode).join('\n'));
    final out=Directory('${temp.path}/index');
    expect(await OfflineAnimeIndex.build(file,out),3);
    index=OfflineAnimeIndex(out);
  });
  tearDown(()async{await temp.delete(recursive:true);});
  test('batched record writes retain exact UTF-8 offsets across flushes',()async{
    final file=File('${temp.path}/many.jsonl');
    await file.writeAsString([
      {'repository':OfflineAnimeIndex.repository,'lastUpdate':'2026-07-04','license':{
        'name':OfflineAnimeIndex.license,'url':'${OfflineAnimeIndex.repository}/blob/2026-27/LICENSE'}},
      for(var i=1;i<=1500;i++)row('Title $i',['日本語 $i','Título $i'],i,10000+i,2024,12),
    ].map(jsonEncode).join('\n'));
    final out=Directory('${temp.path}/many-index');
    expect(await OfflineAnimeIndex.build(file,out),1500);
    final built=OfflineAnimeIndex(out);
    for(final id in [1,500,1000,1500]){
      expect((await built.byId('anilist',id))?.title,'Title $id');
      expect((await built.resolve('日本語 $id',count:12))?.identity.anilist,id);
    }
  });

  test('identities are retrieved locally in multiple languages',()async{
    expect((await index.resolve('日本語',count:12))?.identity.anilist,1);
    expect((await index.resolve('English',year:2021))?.identity.mal,11);
    expect((await index.byId('anidb',1011))?.anilist,1);
    expect((await index.byId('mal',12))?.anilist,2);
    expect((await index.resolve('English Season 2',year:2023))?.identity.anilist,2);
  });
  test('ambiguous aliases and conflicting hints cannot bind',()async{
    expect(await index.resolve('English',count:12),isNull);
    expect(await index.resolve('English',count:12,hint:1),isNull);
    expect(await index.resolve('Original Season 2',year:2021),isNull);
    expect(await index.resolve('Original',hint:2,count:12),isNull);
    expect(await index.resolve('Original 2nd Season'),isNull);
    expect((await index.resolve('Original'))?.confidence,IdentityConfidence.probable);
    expect((await index.resolve('Original',verifiedId:1))?.confidence,IdentityConfidence.confirmed);
  });
  test('alias and ID lookup reuse a decoded row only within one index generation',()async{
    final initial=await index.byId('anilist',1);
    expect(initial,isNotNull);
    expect((await index.resolve('Original'))?.identity,same(initial));
    final next=OfflineAnimeIndex(index.directory);
    expect(await next.byId('anilist',1),isNot(same(initial)));
  });
  test('provider URLs are parsed strictly',(){
    expect(OfflineAnimeIdentity.providerKey('https://anilist.co.evil.com/anime/1'),isNull);
    expect(OfflineAnimeIdentity.providerKey('https://anilist.co/anime/0'),isNull);
    expect(OfflineAnimeIdentity.providerKey('https://myanimelist.net/anime/11/Title'),'mal:11');
  });
  test('bad license cannot activate an index',()async{
    final file=File('${temp.path}/bad.jsonl');
    await file.writeAsString('{"repository":"invalid"}\n');
    await expectLater(OfflineAnimeIndex.build(file,Directory('${temp.path}/bad')),throwsFormatException);
  });

  test('concurrent identity requests share one shard read', () async {
    final parent = Zone.current;
    final target = p.join(index.directory.path,
      'i${OfflineAnimeIndex.shard('title:original')}.jsonl');
    var reads = 0;
    await IOOverrides.runZoned(() async {
      final matches = await Future.wait(List.generate(8,
        (_) => index.resolve('Original', count: 12)));
      expect(matches.map((match) => match?.identity.anilist), everyElement(1));
      expect(reads, 1);
      expect((await index.resolve('Original', count: 12))?.identity.anilist, 1);
      expect(reads, 1);
    }, createFile: (path) {
      final file = parent.run(() => File(path));
      return path != target ? file : _TrackedShard(file, (file, start, end) {
        reads++;
        return file.openRead(start, end);
      });
    });
  });

  test('failed shard reads are removed from the in-flight cache and can retry', () async {
    final parent = Zone.current;
    final target = p.join(index.directory.path,
      'i${OfflineAnimeIndex.shard('title:original')}.jsonl');
    var reads = 0;
    await IOOverrides.runZoned(() async {
      expect(await index.resolve('Original', count: 12), isNull);
      final matches = await Future.wait(List.generate(8,
        (_) => index.resolve('Original', count: 12)));
      expect(matches.map((match) => match?.identity.anilist), everyElement(1));
      expect(reads, 2);
    }, createFile: (path) {
      final file = parent.run(() => File(path));
      return path != target ? file : _TrackedShard(file, (file, start, end) {
        reads++;
        return reads == 1
          ? Stream<List<int>>.error(const FileSystemException('Transient read failure'))
          : file.openRead(start, end);
      });
    });
  });
}
