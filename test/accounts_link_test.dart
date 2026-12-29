import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/providers/tmdb_credential.dart';
import 'package:jiruhub/data/providers/tmdb_provider.dart';
import 'package:jiruhub/services/accounts/anilist_oauth.dart';
import 'package:jiruhub/services/accounts/credentials.dart';

class _Box extends Fake implements Box<dynamic> {
  final data = <dynamic,dynamic>{};
  @override
  dynamic get(dynamic key,{dynamic defaultValue}) => data[key] ?? defaultValue;
  @override
  Future<void> put(dynamic key,dynamic value) async { data[key]=value; }
  @override
  Future<void> putAll(Map<dynamic,dynamic> values) async { data.addAll(values); }
}

class _Ring extends Fake implements FlutterSecureStorage {
  bool locked=false;
  final items=<String,String>{};
  @override
  dynamic noSuchMethod(Invocation call) {
    if (locked) throw StateError('Locked');
    final key=call.namedArguments[#key] as String;
    switch(call.memberName) {
      case #read: return Future<String?>.value(items[key]);
      case #write:
        items[key]=call.namedArguments[#value] as String;
        return Future<void>.value();
      case #delete:
        items.remove(key);
        return Future<void>.value();
      default: return super.noSuchMethod(call);
    }
  }
}

void main() {
  test('legacy migration, profile isolation and sign-out',() async {
    final ring = _Ring();
    final box = _Box();
    box.data['token']='one.two.three';
    final credentials = AccountCredentials(box,'a',storage:ring);
    await credentials.restore('token');
    expect(box.data['token'],startsWith('keyring-v1-'));
    expect(ring.items.values.single,'one.two.three');
    final other = AccountCredentials(box,'b',storage:ring);
    await other.restore('token');
    expect(other.value('token'),isEmpty);
    final restored = AccountCredentials(box,'a',storage:ring);
    await restored.restore('token');
    expect(restored.value('token'),'one.two.three');
    await restored.save('token','',extra:{'user':''});
    expect(ring.items,isEmpty);
    expect(box.data,{'token':'','user':''});
  });

  test('locked keyring preserves an existing value and never records new plaintext',() async {
    final ring=_Ring()..locked=true;
    final box=_Box();
    box.data['token']='old';
    final c=AccountCredentials(box,'a',storage:ring);
    await c.restore('token');
    expect(box.data['token'],'old');
    expect(c.pending,contains('token'));
    await c.save('token','new-secret');
    expect(c.value('token'),'new-secret');
    expect(box.data.toString(),isNot(contains('new-secret')));
    final restart=AccountCredentials(box,'a',storage:ring);
    await restart.restore('token');
    expect(restart.value('token'),isEmpty);
    await restart.save('tmdb',TmdbCredential.managed,publicOption:TmdbCredential.managed);
    expect(box.data['tmdb'],TmdbCredential.managed);
  });

  test('a locked keyring cannot lose the saved session during replacement', () async {
    final ring = _Ring();
    final box = _Box();
    final session = AccountCredentials(box, 'a', storage: ring);
    await session.save('token','saved',extra:{'user':'one'});
    final reference = box.data['token'];
    ring.locked = true;
    final locked = AccountCredentials(box,'a',storage:ring);
    await locked.restore('token');
    expect(locked.value('token'),isEmpty);
    await expectLater(locked.save('token','new',extra:{'user':'two'}),throwsStateError);
    expect(box.data,{'token':reference,'user':'one'});
    ring.locked = false;
    final restart = AccountCredentials(box,'a',storage:ring);
    await restart.restore('token');
    expect(restart.value('token'),'saved');
    expect(ring.items.length,1);
  });

  test('TMDB only enables a working connection and distinguishes absent service and throttling', () async {
    final client = Dio(BaseOptions(baseUrl: TmdbCredential.baseUrl));
    addTearDown(() => client.close(force: true));
    var code = 404;
    Object body = 'Missing route';
    client.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
      final response = Response<dynamic>(requestOptions: request, statusCode: code, data: body);
      if (code == 200) {
        handler.resolve(response);
      } else {
        handler.reject(DioException(requestOptions: request, response: response));
      }
    }));
    Future<TmdbCredentialCheck> check() => TmdbApi.checkCredential(TmdbCredential.managed, client: client);
    expect(await check(), TmdbCredentialCheck.notConfigured);
    expect(await TmdbApi.checkCredential('x.y.z', client: client), TmdbCredentialCheck.unavailable);
    code = 503;
    expect(await check(), TmdbCredentialCheck.notConfigured);
    code = 429;
    expect(await check(), TmdbCredentialCheck.rateLimited);
    code = 200;
    expect(await check(), TmdbCredentialCheck.unavailable);
    body = {'images': {'secure_base_url': 'https://images.example/'}};
    expect(await check(), TmdbCredentialCheck.accepted);
  });

  test('managed TMDB never sends a client credential or query in the URL',() async {
    final dio=Dio(BaseOptions(baseUrl:TmdbCredential.baseUrl));
    late RequestOptions seen;
    dio.interceptors.add(InterceptorsWrapper(onRequest:(request,handler) {
      seen=request;
      handler.resolve(Response<dynamic>(requestOptions:request,statusCode:200,data:<String,dynamic>{}));
    }));
    await TmdbCredential.parse(TmdbCredential.managed)!.get<dynamic>(dio,'search/tv',query:{'query':'Luna'});
    expect(seen.method,'POST');
    expect(seen.uri.scheme,'https');
    expect(seen.uri.path,'/api/tmdb');
    expect(seen.uri.hasQuery,isFalse);
    expect(seen.followRedirects,isFalse);
    expect(seen.headers.containsKey('Authorization'),isFalse);
    expect(seen.data,{'path':'search/tv','query':{'query':'Luna'}});
    await TmdbCredential.parse('a.b.c')!.get<dynamic>(dio,'configuration');
    expect(seen.uri.host,'api.themoviedb.org');
    expect(seen.headers['Authorization'],'Bearer a.b.c');
    dio.close();
  });

  test('desktop OAuth uses the registered public client and a fresh state', () async {
    final states = <String>{};
    for (var i = 0; i < 2; i++) {
      Uri? request;
      Uri? callback;
      final flow = AniListLoopback();
      final token = await flow.authorize((uri) async {
        request = uri;
        callback = flow.callbackUri;
        flow.cancel();
        return true;
      }, port: 0);
      expect(token, isNull);
      expect(request?.origin, 'https://anilist.co');
      expect(request?.path, '/api/v2/oauth/authorize');
      final params = request!.queryParameters;
      expect(params['client_id'], AniListLoopback.clientId);
      expect(params['response_type'], 'token');
      expect(params.keys, unorderedEquals(['client_id', 'response_type', 'state']),
          reason: 'AniList rejects redirect_uri in the implicit grant');
      expect(callback!.replace(port: 49328).toString(), AniListLoopback.redirect);
      expect(flow.callbackUri, isNull);
      expect(params['state'], isNotEmpty);
      states.add(params['state']!);
    }
    expect(states, hasLength(2));
    expect(AniListLoopback.redirect, 'http://127.0.0.1:49328/eri/anilist');
  });

  test('occupied loopback port never launches the browser', () async {
    final busy = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => busy.close(force: true));
    var opened = false;
    final token = await AniListLoopback().authorize((_) async {
      opened = true;
      return false;
    }, port: busy.port);
    expect(token, isNull);
    expect(opened, isFalse);
  });

  test('a denial with the expected state cancels without waiting for timeout', () async {
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => client.close(force: true));
    final flow = AniListLoopback();
    final denied = flow.authorize((uri) async {
      final callback = flow.callbackUri!;
      final state = uri.queryParameters['state']!;
      final request = await client.postUrl(callback.resolve('/eri/result'));
      request.headers.set('origin', callback.origin);
      request.headers.set('content-type', 'application/x-www-form-urlencoded');
      final data = utf8.encode('state=$state&error=access_denied');
      request.contentLength = data.length;
      request.add(data);
      final response = await request.close();
      await response.drain<void>();
      return true;
    }, port: 0);
    expect(await denied.timeout(const Duration(seconds: 3)), isNull);
  });

  test('loopback requires exact origin, path and state, then stops listening',() async {
    final client=HttpClient()..findProxy=(_)=>'DIRECT';
    addTearDown(()=>client.close(force:true));
    final statuses=<int>[];
    final flow = AniListLoopback();
    final token=await flow.authorize((uri) async {
      final cb=flow.callbackUri!;
      final state=uri.queryParameters['state']!;
      final page=await (await client.getUrl(cb)).close();
      statuses.add(page.statusCode);
      final html = await utf8.decoder.bind(page).join();
      expect(html, contains('history.replaceState'));
      expect(html, isNot(contains(state)));
      Future<void> send(String origin,String value) async {
        final req=await client.postUrl(cb.resolve('/eri/result'));
        req.headers.set('origin',origin);
        req.headers.set('content-type','application/x-www-form-urlencoded');
        final data=utf8.encode('state=$value&access_token=a.b.c');
        req.contentLength=data.length;
        req.add(data);
        final response=await req.close();
        statuses.add(response.statusCode);
        await response.drain<void>();
      }
      await send('https://example.org',state);
      await send(cb.origin,'wrong');
      await send(cb.origin,'');
      await send(cb.origin,'$state&state=$state');
      await send(cb.origin,state);
      return true;
    },id:'1',port:0,timeout:const Duration(seconds:3));
    expect(statuses,[200,400,400,400,400,204]);
    expect(token,'a.b.c');
  });
}
