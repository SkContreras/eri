import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:isar/isar.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/data/services/unified_catalog_store.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/models/storage_revision.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:path/path.dart' as p;

class _Settings implements Box<dynamic> {
  final stored = <String, Object?>{};
  int reads = 0;
  int writes = 0;

  @override
  Future<void> put(dynamic key,dynamic value) async {
    writes++;
    stored[key as String]=value;
  }

  @override
  dynamic get(dynamic key, {dynamic defaultValue}) {
    reads++;
    return stored[key] ?? defaultValue;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

ExtensionService _source(String package, String version) =>
    ExtensionService()
      ..extension = Extension(
        package: package,
        name: package,
        version: version,
        author: '',
        lang: '',
        license: '',
        type: ExtensionType.bangumi,
        webSite: '',
      );

History _history(int id, String package, String url) => History()
  ..id = id
  ..package = package
  ..url = url
  ..type = ExtensionType.bangumi
  ..episodeGroupId = 0
  ..episodeId = 0
  ..title = 'History $id'
  ..episodeTitle = 'Episode 1'
  ..progress = '0'
  ..totalProgress = '100';

Favorite _favorite(int id, String package, String url) => Favorite()
  ..id = id
  ..package = package
  ..url = url
  ..type = ExtensionType.bangumi
  ..title = 'Favorite $id';

ExtensionSetting _setting(int id, String package, String key) =>
    ExtensionSetting()
      ..id = id
      ..package = package
      ..key = key
      ..title = key
      ..type = ExtensionSettingType.input
      ..defaultValue = '';

void main() {
  final settings = _Settings();
  final nativeLibrary = File(
    p.join(Directory.current.path, 'app', 'lib', 'libisar.so'),
  );
  final nativeAvailable =
      Platform.isLinux &&
      Abi.current() == Abi.linuxX64 &&
      nativeLibrary.existsSync();
  final nativeSkip = nativeAvailable
      ? false
      : 'Bundled Linux x64 Isar core required';
  Directory? databaseDirectory;

  setUpAll(() async {
    JiruHubStorage.settings = settings;
    if (nativeAvailable) {
      await Isar.initializeIsarCore(
        libraries: {Abi.linuxX64: nativeLibrary.absolute.path},
      );
      databaseDirectory = await Directory.systemTemp.createTemp(
        'sameeri-storage-regression-',
      );
      JiruHubStorage.database = await Isar.open(
        [
          FavoriteSchema,
          HistorySchema,
          ExtensionSettingSchema,
          MangaSettingSchema,
          JiruHubDetailSchema,
          TMDBSchema,
          StorageRevisionSchema,
        ],
        directory: databaseDirectory!.path,
        name: 'data-storage-regression',
      );
    }
  });

  setUp(() {
    settings.stored.clear();
    settings.reads = 0;
    settings.writes = 0;
    ExtensionUtils.runtimes.clear();
  });

  tearDownAll(() async {
    ExtensionUtils.runtimes.clear();
    if (databaseDirectory != null) {
      await JiruHubStorage.database.close(deleteFromDisk: true);
      await databaseDirectory!.delete(recursive: true);
    }
  });

  test('known sources retain ordering, version checks and twelve-result bound with one snapshot', () {
    ExtensionUtils.runtimes['target'] = _source('target', '2');
    final bindings = <String, Object?>{
      'malformed': {},
      jsonEncode(['target', '/conflict']): {
        'conflict': true,
        'root': 1,
        'release': 1,
        'version': '2',
      },
      jsonEncode(['target', '/old']): {'root': 1, 'release': 1, 'version': '1'},
      jsonEncode(['target', '/other-root']): {
        'root': 2,
        'release': 1,
        'version': '2',
      },
      jsonEncode(['target', '/invalid-release']): {
        'root': 1,
        'release': '1',
        'version': '2',
      },
      for (var i = 0; i < 20; i++) ...{
        jsonEncode(['other', '/$i']): {
          'root': 1,
          'release': i + 1,
          'version': '2',
        },
        jsonEncode(['target', '/$i']): {
          'root': 1,
          'release': i + 1,
          'version': '2',
        },
      },
    };
    settings.stored[UnifiedCatalogStore.bindingsKey] = bindings;

    expect(UnifiedCatalogStore.knownSources(1, 'target'), [
      for (var i = 0; i < 12; i++) (url: '/$i', release: i + 1),
    ]);
    expect(settings.reads, 1);
    expect(bindings.length, 45); // The snapshot does not mutate persisted data.
  });

  test('multi-package source lookup scans settings once and keeps individual limits', () {
    settings.stored[UnifiedCatalogStore.bindingsKey] = {
      for(final package in ['a','b','c'])
        for(var i=0;i<16;i++)
          jsonEncode([package,'/$i']): {'root': 7,'release': i+1},
    };
    final rows=UnifiedCatalogStore.knownSourcesByPackage(7,['a','b']);
    expect(settings.reads,1);
    expect(rows.keys,['a','b']);
    expect(rows['a']!.length,12);
    expect(rows['b']!.last,(url:'/11',release:12));
  });

  test('remember serializes concurrent catalogs and skips identical rewrites', () async {
    UnifiedEpisodeCatalog catalog(int id,String name){
      final release=OfficialInstallment(id:id,title:name,aliases:[name],
        format:'TV',count:1,date:null,finished:true,
        prequels:const {},sequels:const {},related:const {});
      final graph=OfficialAnimeStructure.build(release,[release]);
      return UnifiedEpisodeCatalog.build(graph,null,[
        CatalogSourceDetail(package:'source',version:'1',name:'Source',url:'/$id',
          detail:ExtensionDetail(title:name,episodes:[
            ExtensionEpisodeGroup(title:'Episodes',urls:[
              ExtensionEpisode(name:'Episode 1',url:'/ep/$id'),
            ]),
          ])),
      ]);
    }
    final a=catalog(1,'First'),b=catalog(2,'Second');
    await Future.wait([UnifiedCatalogStore.remember(a),UnifiedCatalogStore.remember(b)]);
    expect(UnifiedCatalogStore.rootFor('source','/1'),1);
    expect(UnifiedCatalogStore.rootFor('source','/2'),2);
    expect((settings.stored[UnifiedCatalogStore.seriesKey] as Map).length,2);
    final writes=settings.writes;
    await UnifiedCatalogStore.remember(a);
    expect(settings.writes,writes);
  });

  test('upgrade keeps matching source URLs for background checks only until revalidated',()async{
    final saved=jsonEncode(['target','/show']);
    ExtensionUtils.runtimes['target']=_source('target','2');
    settings.stored[UnifiedCatalogStore.bindingsKey]={
      saved:{'root':7,'release':8,'version':'1','title':'Series','sourceTitle':'Series II'},
    };
    expect(UnifiedCatalogStore.knownSources(7,'target'),isEmpty);
    expect(UnifiedCatalogStore.knownSourcesByPackage(7,['target'],recheck:true)['target'],
      [(url:'/show',release:8)]);
    await UnifiedCatalogStore.revalidate('target','/show',ExtensionDetail(title:'Other'));
    expect(UnifiedCatalogStore.destinationIndex(),isEmpty);
    await UnifiedCatalogStore.revalidate('target','/show',ExtensionDetail(title:'Series II (TV)'));
    expect(UnifiedCatalogStore.releaseFor('target','/show'),8);
    expect(UnifiedCatalogStore.releaseFor('target','/other'),isNull);
    expect(UnifiedCatalogStore.destinationIndex().values.single.root,7);
  });

  test('known sources preserve missing-runtime behavior and reject stale installed versions', () {
    settings.stored[UnifiedCatalogStore.bindingsKey] = {
      jsonEncode(['missing', '/saved']): {
        'root': 7,
        'release': 8,
        'version': '1',
      },
    };
    expect(UnifiedCatalogStore.knownSources(7, 'missing'), [
      (url: '/saved', release: 8),
    ]);
    ExtensionUtils.runtimes['missing'] = _source('missing', '2');
    expect(UnifiedCatalogStore.knownSources(7, 'missing'), isEmpty);
  });

  test('known sources preserve normalized-key lookup for legacy aliases', () {
    settings.stored[UnifiedCatalogStore.bindingsKey] = {
      '["target", "/saved"]': {'root': 9, 'release': 99},
      jsonEncode(['target', '/saved']): {'root': 7, 'release': 8},
      '["target", "/orphan"]': {'root': 7, 'release': 10},
    };
    expect(UnifiedCatalogStore.knownSources(7, 'target'), [
      (url: '/saved', release: 8),
      (url: '/saved', release: 8),
    ]);
    expect(settings.reads, 1);
  });

  test('poster batches use both index fields and retain legacy duplicate pages', () async {
    final db = JiruHubStorage.database;
    JiruHubDetail row(int id, String package, String url) => JiruHubDetail()
      ..id = id
      ..package = package
      ..url = url
      ..data = jsonEncode({'title': 'Saved anime'});
    await db.writeTxn(() => db.jiruHubDetails.putAll([
      row(10001, 'art-a', '/one'), row(10002, 'art-a', '/one'),
      row(10003, 'art-b', '/two'), row(10004, 'art-b', '/one'),
      row(10005, 'art-a', '/two'),
    ]));
    final rows = await DatabaseService.getCatalogDetailsForSources([
      (package: 'art-a', url: '/one'), (package: 'art-b', url: '/two'),
    ]);
    expect(rows.map((row) => row.id).toSet(), {10001, 10002, 10003});
    expect(await DatabaseService.getCatalogDetailsForSources([]), isEmpty);
  }, skip: nativeSkip);

  test('indexed history lookup preserves the first primary ID for legacy duplicate destinations', () async {
    final db = JiruHubStorage.database;
    await db.writeTxn(
      () => db.historys.putAll([
        _history(90, 'target', '/anime'),
        _history(3, 'target', '/anime'),
        _history(80, 'target', '/anime'),
        _history(1, 'other', '/anime'),
      ]),
    );
    final previous = await db.historys
        .filter()
        .packageEqualTo('target')
        .urlEqualTo('/anime')
        .findFirst();
    final indexed = await DatabaseService.getHistoryByPackageAndUrl(
      'target',
      '/anime',
    );
    expect(previous?.id, 3);
    expect(indexed?.id, previous?.id);
    expect(
      await DatabaseService.getHistoryByPackageAndUrl('target', '/missing'),
      isNull,
    );
  }, skip: nativeSkip);

  test(
    'indexed favorite lookup and deletion preserve all matching destinations',
    () async {
      final db = JiruHubStorage.database;
      await db.writeTxn(
        () => db.favorites.putAll([
          _favorite(15, 'target', '/anime'),
          _favorite(2, 'target', '/anime'),
          _favorite(1, 'other', '/anime'),
        ]),
      );
      expect(
        await DatabaseService.isFavorite(package: 'target', url: '/anime'),
        isTrue,
      );
      await DatabaseService.toggleFavorite(
        package: 'target',
        url: '/anime',
        name: 'Anime',
      );
      expect(
        await DatabaseService.isFavorite(package: 'target', url: '/anime'),
        isFalse,
      );
      expect(
        await DatabaseService.isFavorite(package: 'other', url: '/anime'),
        isTrue,
      );
    },
    skip: nativeSkip,
  );

  test('serialized upserts never duplicate a destination or clobber another key',()async {
    final db=JiruHubStorage.database;
    final existing=_history(22,'series','/other');
    await db.writeTxn(()async{
      await db.historys.clear();
      await db.historys.put(existing);
      await db.historys.putAll([_history(31,'legacy','/same'),_history(37,'legacy','/same')]);
    });
    final ids=await Future.wait([for (var n=0;n<5;n++)
      DatabaseService.putHistory(_history(22,'series','/target')..progress=n.toString())]);
    expect(ids.toSet(),hasLength(1));
    expect(ids.first,isNot(22));
    expect((await db.historys.get(22))?.url,'/other');
    expect(await db.historys.count(),4);
    expect(await DatabaseService.putHistory(_history(Isar.autoIncrement,'legacy','/same')..progress='75'),31);
    expect((await db.historys.get(31))?.progress,'75');
    expect((await db.historys.get(37))?.progress,'0');
    final details=await Future.wait([for(var n=0;n<5;n++)
      DatabaseService.putJiruHubDetail('series','/target',ExtensionDetail(title:'T$n'))]);
    expect(details.toSet(),hasLength(1));
    expect(await db.jiruHubDetails.where().packageUrlEqualTo('series','/target').count(),1);
  },skip:nativeSkip);

  test('indexed extension settings retain primary ID ordering', () async {
    final db = JiruHubStorage.database;
    await db.writeTxn(
      () => db.extensionSettings.putAll([
        _setting(13, 'target', 'b'),
        _setting(2, 'target', 'a'),
        _setting(9, 'other', 'a'),
      ]),
    );
    final rows = await DatabaseService.getExtensionSettings('target');
    expect(rows.map((row) => row.id), [2, 13]);
    expect((await DatabaseService.getExtensionSetting('target', 'b'))?.id, 13);
    expect(
      await DatabaseService.getExtensionSetting('target', 'missing'),
      isNull,
    );
  }, skip: nativeSkip);

  test('v1 migration awaits batch updates and preserves missing/null references', () async {
    final db = JiruHubStorage.database;
    final metadata = TMDBDetail(
      id: 17, mediaType: 'tv', title: 'Anime', cover: '', genres: [],
      languages: [], images: [], status: '', casts: [], releaseDate: '',
      runtime: 24, originalTitle: 'Anime',
    );
    JiruHubDetail detail(int id, int? tmdbId) => JiruHubDetail()
      ..id = id
      ..package = 'migration'
      ..url = '/$id'
      ..data = '{}'
      ..tmdbID = tmdbId;
    await db.writeTxn(() async {
      await db.tMDBs.clear();
      await db.jiruHubDetails.clear();
      await db.tMDBs.put(TMDB()
        ..id = 41
        ..tmdbID = 17
        ..mediaType = ''
        ..data = jsonEncode(metadata.toJson()));
      await db.jiruHubDetails.putAll([
        detail(1, 17), detail(2, 17), detail(3, null), detail(4, 999),
      ]);
    });
    try {
      await JiruHubStorage.migrateV1ToV2(db.directory!, name:db.name,
          testLibrary:nativeLibrary.absolute.path);
      expect((await db.tMDBs.get(41))?.mediaType, 'tv');
      expect((await db.jiruHubDetails.get(1))?.tmdbID, 41);
      expect((await db.jiruHubDetails.get(2))?.tmdbID, 41);
      expect((await db.jiruHubDetails.get(3))?.tmdbID, isNull);
      expect((await db.jiruHubDetails.get(4))?.tmdbID, 999);
    } finally {
      await db.writeTxn(() async {
        await db.tMDBs.clear();
        await db.jiruHubDetails.clear();
      });
    }
  }, skip: nativeSkip);

  test('a failed second batch rolls back, and retry never remaps a local ID twice',()async{
    final db=JiruHubStorage.database;
    final payload=jsonEncode(TMDBDetail(id:7,mediaType:'tv',title:'Sample',
      cover:'',genres:[],languages:[],images:[],status:'',casts:[],releaseDate:'',
      runtime:24,originalTitle:'Sample').toJson());
    Future<void> migrate()=>JiruHubStorage.migrateV1ToV2(db.directory!,name:db.name,
      testLibrary:nativeLibrary.absolute.path);
    Future<void> reset() => db.writeTxn(()async{
      await db.tMDBs.clear();
      await db.jiruHubDetails.clear();
      await db.storageRevisions.clear();
    });
    await reset();
    try {
      final rows=[for(var i=1;i<=65;i++) TMDB()..id=i..tmdbID=i+1..mediaType=''..data=payload];
      rows.last.data='{';
      await db.writeTxn(()async{
        await db.tMDBs.putAll(rows);
        await db.jiruHubDetails.putAll([for(var i=1;i<=130;i++) JiruHubDetail()
          ..package='old'..url='/$i'..tmdbID=3..data='{}']);
      });
      await expectLater(migrate(),throwsFormatException);
      expect((await db.tMDBs.get(1))?.mediaType,'');
      expect(await db.storageRevisions.count(),0);
      expect((await db.jiruHubDetails.get(130))?.tmdbID,3);
      await db.writeTxn(()=>db.tMDBs.put(rows.last..data=payload));
      await migrate();
      expect((await db.jiruHubDetails.get(130))?.tmdbID,2);
      await migrate();
      expect((await db.jiruHubDetails.get(130))?.tmdbID,2);
      expect((await db.tMDBs.get(65))?.mediaType,'tv');
      expect((await db.storageRevisions.get(1))?.version,2);
    }finally{await reset();}
  },skip:nativeSkip);

  test('index order and limits apply before materializing recent lists',()async{
    final db=JiruHubStorage.database;
    await db.writeTxn(()async{
      await db.favorites.clear();
      await db.jiruHubDetails.clear();
      for(var i=0;i<90;i++){
        final date=DateTime.utc(2026).add(Duration(days:i));
        await db.favorites.put(_favorite(100-i,'feed','/$i')
          ..type=ExtensionType.values[i%3]..date=date);
        await db.jiruHubDetails.put(JiruHubDetail()..id=100-i..package='feed'
          ..url='/$i'..updateTime=date..data='{}');
      }
    });
    expect((await DatabaseService.getFavoritesByType(limit:2)).map((r)=>r.url),['/89','/88']);
    expect((await DatabaseService.getFavoritesByType(type:ExtensionType.manga,limit:2)).map((r)=>r.url),['/87','/84']);
    expect(await DatabaseService.getFavoritesByType(type:ExtensionType.bangumi),hasLength(30));
    final recent=await DatabaseService.getRecentCatalogDetails();
    expect(recent,hasLength(60));
    expect(recent.first.url,'/89');
    expect(recent.last.url,'/30');
  },skip:nativeSkip);

  test('parallel registration preserves selection and large JSON round trips',()async{
    final ids=await Future.wait([for(var i=0;i<5;i++)
        DatabaseService.registerExtensionSetting(_setting(Isar.autoIncrement,'race','selected'))]);
    expect(ids.toSet(),hasLength(1));
    await DatabaseService.putExtensionSetting('race','selected','user');
    await DatabaseService.registerExtensionSetting(_setting(Isar.autoIncrement,'race','selected')..title='new');
    expect((await DatabaseService.getExtensionSetting('race','selected'))?.value,'user');
    final text='é'*140000;
    final meta=TMDBDetail(id:900,mediaType:'tv',title:'Large',cover:'',genres:[],
      languages:[],images:[],status:'',casts:[],releaseDate:'',runtime:24,
      originalTitle:'Large',overview:text);
    final local=await DatabaseService.putTMDBDetail(900,meta,'tv');
    expect((await DatabaseService.getTMDBDetail(local))?.overview,text);
    expect((await DatabaseService.getTMDBDetails([local,local]))[local]?.overview,text);
    await DatabaseService.putJiruHubDetail('race','/large',ExtensionDetail(title:'Large',desc:text));
    final saved=await DatabaseService.getJiruHubDetail('race','/large');
    expect(jsonDecode(saved!.data)['desc'],text);
  },skip:nativeSkip);

  test('TMDB storage lookup continues to use the local ID rather than the remote ID', () async {
    final metadata = TMDBDetail(
      id: 7,
      mediaType: 'tv',
      title: 'Anime',
      cover: '',
      genres: [],
      languages: [],
      images: [],
      status: '',
      casts: [],
      releaseDate: '',
      runtime: 24,
      originalTitle: 'Anime',
    );
    final db = JiruHubStorage.database;
    await db.writeTxn(
      () => db.tMDBs.put(
        TMDB()
          ..id = 31
          ..tmdbID = 7
          ..mediaType = 'tv'
          ..data = jsonEncode(metadata.toJson()),
      ),
    );
    expect((await DatabaseService.getTMDBDetail(31))?.id, 7);
    expect(await DatabaseService.getTMDBDetail(7), isNull);
  }, skip: nativeSkip);
}
