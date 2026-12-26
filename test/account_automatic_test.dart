import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/services/profiles/devices.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/services/accounts/account_preferences.dart';
import 'package:jiruhub/data/services/anime_themes_sync.dart';

typedef Json = Map<String, dynamic>;
final calls = <Json>[];
final state = <String, dynamic>{'ListMode': 'list'};
final secrets = <String, dynamic>{
  'anilist': {'key': 'synthetic.viewer.token', 'id': '94'},
  'animethemes': {'key': 'mocksession', 'id': '234'},
};
int revision = 1;
Future<void> Function()? beforeSaveReply;

class Headers extends Fake implements HttpHeaders {
  final values = <String, Object>{};
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) =>
      values[name.toLowerCase()] = value;
  @override
  set contentType(ContentType? contentType) {}
}

class Reply extends StreamView<List<int>> implements HttpClientResponse {
  Reply(Json data) : super(Stream.value(utf8.encode(jsonEncode(data))));
  @override
  int get statusCode => 200;
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw Exception('reply ${invocation.memberName}');
}

class Request extends Fake implements HttpClientRequest {
  @override
  final Headers headers = Headers();
  @override
  set followRedirects(bool value) {}
  @override
  set contentLength(int value) {}
  final bytes = <int>[];
  @override
  void add(List<int> next) => bytes.addAll(next);
  @override
  Future<HttpClientResponse> close() async {
    if (headers.values['authorization'] != 'Bearer fake') {
      throw Exception('auth');
    }
    final patch = jsonDecode(utf8.decode(bytes)) as Json;
    calls.add(patch);
    if (patch.containsKey('expected')) {
      if (patch['expected'] != revision) return Reply({'status': 'conflict'});
      state.addAll(patch['prefs'] as Json);
      secrets.addAll(patch['links'] as Json);
      secrets.removeWhere((k, v) => v == null);
      revision++;
      final onSaved = beforeSaveReply;
      beforeSaveReply = null;
      if (onSaved != null) await onSaved();
    }
    return Reply({
      'status': 'ok',
      'revision': revision,
      'devices': <Json>[],
      'settings': state,
      'linked': <String, String>{},
      if (patch['restore'] == true) 'credentials': secrets,
    });
  }
}

class Client extends Fake implements HttpClient {
  @override
  set connectionTimeout(Duration? value) {}
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    if (method != 'POST' || url.path != '/rest/v1/rpc/eri_account_state') {
      throw Exception('unexpected');
    }
    return Request();
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Logged-in Eri profile uses the same service, imports, updates, unlinks and pauses',
    () async {
      final directory = await Directory.systemTemp.createTemp('eri-qa');
      Hive.init(directory.path);
      final box = JiruHubStorage.settings = await Hive.openBox<dynamic>('test');
      await box.putAll({
        'eri-oauth-enabled': true,
        'TMDBKey': 'eri:tmdb',
        'AniListToken': '',
        'AniListUserId': '',
        'downloadPath': 'do-not-share',
        'SameeriAnimeThemesEnabled': false,
        'ListMode': 'grid',
      });
      FlutterSecureStorage.setMockInitialValues({
        'eri-social-v1-local': jsonEncode({
          'uid': 'subject',
          'provider': 'google',
          'access': 'fake',
          'refresh': 'fake',
          'until': DateTime.now().millisecondsSinceEpoch + 300000,
        }),
      });
      final community = Community.shared;
      final service = AccountPreferences.shared;
      addTearDown(() async {
        service.stop();
        community.stop();
        await Hive.close();
        await directory.delete(recursive: true);
      });
      await HttpOverrides.runZoned(() async {
        Future<void> nextExchange() async {
          final changed = Completer<void>();
          void listener() {
            if (!changed.isCompleted) changed.complete();
          }

          service.addListener(listener);
          try {
            await changed.future.timeout(const Duration(seconds: 12));
            expect(service.failed, false);
          } finally {
            service.removeListener(listener);
          }
        }

        await community.start();
        service.start();
        expect(community.accountId, 'subject');
        await nextExchange(); // First automatic claim completes after Hive commits.
        expect(service.enabled, true);
        expect(box.get('eri-linked-owner-v1'), 'subject');
        await service.enable('unrelated');
        expect(box.get('eri-linked-owner-v1'), 'subject');
        expect(calls, isEmpty);
        expect(service.enabled, true);
        await nextExchange();
        expect(service.failed, false);
        expect(calls.first['inventory']['id'].length, 43);
        expect(calls.first['inventory']['platform'], ManagedVault.label);
        expect(box.get('ListMode'), 'list');
        expect(box.get('AniListToken'), 'synthetic.viewer.token');
        expect((await AnimeThemesSync.shared.linkedSession())?.id, 234);
        expect(secrets['tmdb']['key'], 'eri:tmdb');
        // Change the preference again while the first upload is in flight.
        // Even reverting to the old value must trigger a second upload.
        beforeSaveReply = () => box.put('ListMode', 'list');
        await box.put('ListMode', 'grid');
        await nextExchange();
        expect(state['ListMode'], 'grid');
        expect(box.get('ListMode'), 'list');
        await nextExchange();
        expect(state['ListMode'], 'list');
        expect(box.get('ListMode'), 'list');
        await box.put('ListMode', 'grid');
        await nextExchange();
        expect(state['ListMode'], 'grid');
        expect(jsonEncode(calls), isNot(contains('do-not-share')));
        expect(jsonEncode(calls), isNot(contains('synthetic.viewer.token')));
        secrets.clear();
        revision++;
        state['ListMode'] = 'list';
        service.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await nextExchange();
        expect(service.failed, false);
        expect(box.get('ListMode'), 'list');
        expect(box.get('AniListToken'), '');
        expect(box.get('TMDBKey'), '');
        expect(await AnimeThemesSync.shared.linkedSession(), isNull);
        expect(box.get('downloadPath'), 'do-not-share');
        await service.pause();
        final count = calls.length;
        await box.put('ListMode', 'grid');
        await Future<void>.delayed(const Duration(milliseconds: 2300));
        expect(calls.length, count);
        expect(state['ListMode'], 'list');
      }, createHttpClient: (_) => Client());
    },
  );
}
