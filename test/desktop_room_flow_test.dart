import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/services/media/episode_stream_startup.dart';
import 'package:jiruhub/services/watch_party/desktop_room.dart';
import 'package:jiruhub/services/watch_party/destination.dart';
import 'package:jiruhub/services/watch_party/playlist.dart';
import 'package:jiruhub/services/watch_party/session.dart';
import 'package:jiruhub/services/watch_party/protocol.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:media_kit/media_kit.dart';

const _package = 'animeav1.com';
const _url = 'https://animeav1.com/media/eri-fixture';
final _page = PartyDestination.catalog(_package, _url)!;
final _keys = PartyPlaylist(
  package: _package,
  detail: _url,
  group: 0,
  episodes: [
    for (final i in [1, 2])
      ExtensionEpisode(name: 'Episodio $i', url: 'local$i'),
  ],
  canonical: const {},
);
PartyDestination _episode(int index) => PartyDestination.catalog(
  _package,
  _url,
  group: 0,
  episode: _keys.at(index),
  sourceKey: _keys.at(index),
)!;

Future<void> _wait(bool Function() match, String label) async {
  final time = Stopwatch()..start();
  while (!match()) {
    if (time.elapsed.inSeconds > 10) fail(label);
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

class _Decoder {
  _Decoder(this.fps);
  final int fps;
  final shell = DesktopRoom()..enabled = true;
  PartySession get session => shell.session;
  final player = Player(
    configuration: const PlayerConfiguration(
      vo: 'null',
      muted: true,
      protocolWhitelist: ['file', 'data'],
    ),
  );
  bool loaded = false, block = false;
  int? selected;
  int starts = 0;
  final subscriptions = <StreamSubscription<dynamic>>[];
  late final bridge = PartyPlayer(
    read: () {
      final index = selected, state = player.state;
      if (index == null || !loaded || state.duration <= Duration.zero) {
        return null;
      }
      return PartyFrame(
        _keys.at(index)!,
        state.position.inMilliseconds,
        state.duration.inMilliseconds,
        state.playing,
        state.rate,
      );
    },
    pause: player.pause,
    play: () async {
      starts++;
      await player.play();
    },
    seek: (ms) => player.seek(Duration(milliseconds: ms)),
    rate: player.setRate,
    select: (key) {
      final index = _keys.resolve(key);
      if (index == null) return false;
      if (index != selected) unawaited(open(index));
      return true;
    },
  );
  Future<void> configure() async {
    final native = player.platform as NativePlayer;
    await native.setProperty('vid', 'auto');
    await native.setProperty('ao', 'null');
    subscriptions.add(player.stream.buffering.listen((_) => session.changed()));
    subscriptions.add(
      player.stream.playing.listen((_) {
        if (!session.following) session.changed();
      }),
    );
  }

  void detail({required bool ready}) => shell.showDetail(this, _page, (target) {
    final index = _keys.resolve(target.sourceKey!);
    if (index == null) return false;
    unawaited(open(index));
    return true;
  }, ready: ready);
  Future<void> open(int index) async {
    loaded = false;
    selected = index;
    shell.bind(bridge, () => loaded && !block && !player.state.buffering);
    shell.opening(_episode(index));
    session.changed();
    await player.pause();
    final file = File('docs/pruebas/cadencia-60fps/cadence-$fps.mp4').absolute;
    final opened = await reopenEpisodeStream(
      player,
      file.uri.toString(),
      null,
      position: Duration.zero,
      originalDuration: Duration.zero,
      resume: false,
      active: () => selected == index,
      onSeek: () {},
    );
    if (selected != index) return;
    if (!opened) fail('Could not open fixture at $fps fps');
    loaded = true;
    session.changed();
  }

  Future<void> dispose() async {
    for (final sub in subscriptions) {
      await sub.cancel();
    }
    await session.dispose();
    await player.dispose();
    shell.issue.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'mobile room follows host from home to a verified source and back',
    () async {
      final host = DesktopRoom()..enabled = true;
      final guest = DesktopRoom()..enabled = true;
      final previous = ExtensionUtils.runtimes.remove(_package);
      final routes = <PartyDestination?>[];
      guest.mobileBrowse = routes.add;
      try {
        expect(host.session.canStart, isTrue);
        await host.session.host(address: InternetAddress.loopbackIPv4);
        await _wait(() => host.session.invitation != null, 'No invitation');
        await guest.session.join(host.session.invitation!);
        await _wait(
          () =>
              host.session.people == 2 &&
              guest.session.destination?.home == true,
          'Join failed',
        );
        host.showDetail(host, _page, (_) => false, ready: true);
        await _wait(
          () => guest.issue.value == 'source',
          'Missing source accepted',
        );
        expect(routes.whereType<PartyDestination>(), isEmpty);
        ExtensionUtils.runtimes[_package] = ExtensionService()
          ..extension = Extension(
            package: _package,
            author: '',
            lang: '',
            license: '',
            version: '1',
            type: ExtensionType.bangumi,
            webSite: '',
            name: 'Test only',
          )
          ..isinit = true;
        await guest.retry();
        await _wait(
          () => _page.samePage(routes.lastOrNull),
          'No Android detail navigation',
        );
        guest.showDetail(guest, _page, (_) => false, ready: true);
        await _wait(
          () => !host.session.holding,
          'Guest readiness not received',
        );
        host.home();
        await _wait(
          () =>
              routes.lastOrNull == null &&
              guest.session.destination?.home == true,
          'Did not navigate home',
        );
      } finally {
        ExtensionUtils.runtimes.remove(_package);
        if (previous != null) ExtensionUtils.runtimes[_package] = previous;
        await guest.session.dispose();
        await host.session.dispose();
        guest.issue.dispose();
        host.issue.dispose();
      }
    },
  );

  test(
    'desktop shell follows catalogue from home and acknowledges each real paused decoder',
    () async {
      MediaKit.ensureInitialized(
        libmpv: Platform.environment['ERI_TEST_LIBMPV'],
      );
      final host = _Decoder(24), guest = _Decoder(60);
      final previous = ExtensionUtils.runtimes[_package];
      try {
        await host.configure();
        await guest.configure();
        await host.session.host(address: InternetAddress.loopbackIPv4);
        await _wait(
          () => host.session.invitation != null,
          'Host did not start',
        );
        await guest.session.join(host.session.invitation!);
        await _wait(
          () =>
              host.session.people == 2 &&
              guest.session.destination?.home == true,
          'Guest never reached home',
        );
        // Refuse to fetch a source the guest does not have. Register a local
        // fixture only after testing the recovery action.
        ExtensionUtils.runtimes.remove(_package);
        host.detail(ready: true);
        await _wait(
          () => guest.shell.issue.value == 'source',
          'Missing source was ignored',
        );
        expect(host.session.holding, isTrue);
        expect(host.shell.manualPlayBlocked, isTrue);
        expect(guest.shell.manualPlayBlocked, isTrue);
        ExtensionUtils.runtimes[_package] = ExtensionService()
          ..extension = Extension(
            package: _package,
            author: '',
            lang: '',
            license: '',
            version: '1',
            type: ExtensionType.bangumi,
            webSite: '',
            name: 'Test only',
          )
          ..isinit = false;
        await guest.shell.retry();
        expect(guest.shell.issue.value, 'source');
        expect(host.session.holding, isTrue);
        ExtensionUtils.runtimes[_package]!.isinit = true;
        await guest.shell.retry();
        await _wait(
          () => router.routeInformationProvider.value.uri.path == '/detail',
          'No detail navigation',
        );
        final route = router.routeInformationProvider.value.uri;
        expect(route.queryParameters['package'], _package);
        expect(route.queryParameters['url'], _url);
        guest.detail(ready: false);
        expect(host.session.holding, isTrue);
        guest.detail(ready: true);
        await _wait(
          () => !host.session.holding,
          'Catalogue never became ready',
        );
        expect(host.shell.manualPlayBlocked, isFalse);
        expect(guest.shell.manualPlayBlocked, isTrue);
        host.shell.hideDetail(host);
        await _wait(
          () =>
              guest.session.destination?.home == true &&
              router.routeInformationProvider.value.uri.path == '/',
          'Popping the detail did not return the guest to Home',
        );
        guest.shell.hideDetail(guest);
        await Future<void>.delayed(Duration.zero);
        host.detail(ready: true);
        await _wait(
          () =>
              guest.session.destination?.samePage(_page) == true &&
              router.routeInformationProvider.value.uri.path == '/detail',
          'No navigation after returning home',
        );
        guest.detail(ready: true);
        await _wait(
          () => !host.session.holding,
          'Reloaded catalogue did not settle',
        );
        for (final index in [0, 1]) {
          guest.block = true;
          await host.open(index);
          await _wait(
            () => guest.selected == index && guest.loaded,
            'Guest was not opened automatically',
          );
          await Future<void>.delayed(const Duration(milliseconds: 480));
          expect(host.session.holding, isTrue);
          expect(host.player.state.playing, isFalse);
          expect(guest.player.state.playing, isFalse);
          expect(host.starts, index);
          guest.block = false;
          guest.session.changed();
          await _wait(
            () =>
                host.player.state.playing &&
                guest.player.state.playing &&
                guest.player.state.position.inMilliseconds > 500,
            'Waiting players failed to resume',
          );
          final drift =
              (host.player.state.position - guest.player.state.position)
                  .inMilliseconds
                  .abs();
          expect(drift, lessThan(600));
          expect(host.starts, index + 1);
          // ignore: avoid_print
          print('ERI_ROOM_NATIVE episode=${index + 1} drift_ms=$drift');
        }
        await host.session.leave();
        await _wait(
          () =>
              guest.session.phase == PartyPhase.ended &&
              router.routeInformationProvider.value.uri.path == '/',
          'Guest did not return home',
        );
      } finally {
        if (previous == null) {
          ExtensionUtils.runtimes.remove(_package);
        } else {
          ExtensionUtils.runtimes[_package] = previous;
        }
        await guest.dispose();
        await host.dispose();
        await MediaKit.waitForPendingDisposals().timeout(
          const Duration(seconds: 20),
        );
      }
    },
    skip:
        !(Platform.isLinux || Platform.isWindows) ||
        Platform.environment['ERI_NATIVE_OFFLINE_TEST'] != '1',
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
