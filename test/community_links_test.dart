import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/community/desktop_links.dart';
import 'package:jiruhub/services/community/links.dart';
import 'package:jiruhub/services/community/linux_links.dart';
import 'package:jiruhub/services/profiles/account.dart';
import 'package:jiruhub/services/watch_party/cloud_config.dart';
import 'package:jiruhub/services/watch_party/protocol.dart';

void main() {
  test('music links carry only a bounded caption and a public theme ID', () {
    final link = EriLink.music('42', '春 · 🎶' * 60)!;
    expect(link.shareUrl.length, lessThanOrEqualTo(620));
    expect(EriLink.parseChat(link.shareUrl)?.musicId, 42);
    expect(EriLink.parse(link.shareUrl)?.value, link.value);
    for (final id in ['0', '01', '2147483648', 'ab', '1/2', '1#']) {
      expect(EriLink.music(id, 'Spring'), isNull);
      expect(EriLink.parseChat('sameeri://music/$id?q=Spring'), isNull);
    }
    expect(EriLink.parseChat('sameeri://music/42?q=Spring&play=1'), isNull);
    expect(EriLink.parseChat('sameeri://music/42?q=Spring#cmd'), isNull);
  });

  test(
    'Linux bundle upgrades add the protocol once without replacing custom desktop entries',
    () async {
      final root = await Directory.systemTemp.createTemp('eri 100%-');
      try {
        final folder = await Directory('${root.path}/applications').create();
        final file = File('${folder.path}/com.skcontreras.sameeri.desktop');
        final desktop =
            '''[Desktop Entry]
Type=Application
Name=サメeri
Exec="${root.path.replaceAll('%', '%%')}/sameeri/launch-sameeri"
Icon=${root.path}/sameeri/icon.png
Terminal=false
Categories=AudioVideo;Player;Network;
StartupWMClass=sameeri
''';
        await file.writeAsString(desktop);
        expect(await LinuxLinks.upgradeShortcut(root.path), isTrue);
        expect(
          await file.readAsString(),
          contains('launch-sameeri" %u\nMimeType=x-scheme-handler/sameeri;'),
        );
        expect(await LinuxLinks.upgradeShortcut(root.path), isFalse);
        final custom = desktop.replaceFirst('launch-sameeri"', 'custom"');
        await file.writeAsString(custom);
        expect(await LinuxLinks.upgradeShortcut(root.path), isFalse);
        expect(await file.readAsString(), custom);
      } finally {
        await root.delete(recursive: true);
      }
    },
    skip: !Platform.isLinux,
  );

  test(
    'chat recognizes copied invitations and web routes without changing OS commands',
    () {
      final invite = PartyInvite.internet(newPartyKey());
      for (final value in [invite.code, invite.message]) {
        expect(EriLink.parseChat(value)?.value, invite.code);
        expect(EriLink.parse(value), isNull);
      }
      expect(
        EriLink.parseChat('$partySite/amigos')?.kind,
        EriDestination.friends,
      );
      expect(EriLink.parseChat('$partySite/sala')?.kind, EriDestination.room);
      expect(EriLink.parseChat('$partySite/anime/123')?.animeId, 123);
      expect(EriLink.parseChat('$partySite/anime/123/8')?.episode, 8);
      for (final value in [
        'https://other.example/sala#${invite.code}',
        '$partySite/sala#${invite.code}?extra=1',
        '$partySite/amigos?cmd=1',
        '$partySite/anime/123/0',
        'sameeri://sala/ERI1.${invite.room}.ws://127.0.0.1:7000/party',
      ]) {
        expect(EriLink.parseChat(value), isNull);
      }
    },
  );

  test('only allow explicit profile, room and catalogue links', () {
    final invite = PartyInvite.internet(newPartyKey());
    for (final href in [
      'sameeri://sala/${invite.code}',
      invite.shareable,
      '$partySite/#${invite.code}',
    ]) {
      final link = EriLink.parse(href)!;
      expect(link.kind, EriDestination.room);
      expect(link.value, invite.code);
    }
    expect(EriLink.friendTarget('@Hoshi_7'), '@hoshi_7');
    expect(EriLink.friendTarget('abcde1234567'), 'ABCDE1234567');
    expect(EriLink.parse('$partySite/u/hoshi_7')!.value, '@hoshi_7');
    expect(EriLink.parse('sameeri://u/hoshi_7')!.kind, EriDestination.friend);
    expect(EriLink.parse('sameeri://amigos/')!.kind, EriDestination.friends);
    final anime = EriLink.parse('sameeri://anime/23?q=Violet%20Evergarden')!;
    expect(anime.animeId, 23);
    expect(anime.value, 'Violet Evergarden');
    for (final value in [
      'sameeri://sala/ERI1.${invite.room}.ws://127.0.0.1:7000/party',
      'sameeri://sala/${invite.code}?token=1',
      'sameeri://u/../../File',
      'sameeri://anime/1?q=%00',
      'sameeri://anime/1?q=file%3A%2F%2Fbad',
      'sameeri://anime/0?q=hi',
      'sameeri://anime/1?q=name&cmd=open',
      'sameeri://amigos/?cmd=1',
      'https://fake.example/u/hoshi_7',
      'file:///var/tmp/test',
      '--episode-web-probe',
      'sameeri://u/x\n',
    ]) {
      expect(EriLink.parse(value), isNull, reason: value);
    }
  });
  test(
    'web handoff queues cold links and delivers a warm link once to the running window',
    () async {
      final dir = await Directory.systemTemp.createTemp('eri-intents-');
      final first = DesktopLinks(),
          second = DesktopLinks(),
          invalid = DesktopLinks();
      final events = <EriLink>[];
      final completer = Completer<void>();
      try {
        expect(
          await first.start(['sameeri://u/mika_7'], directory: dir),
          isFalse,
        );
        final sub = first.links.listen((event) {
          events.add(event);
          if (events.length == 2) completer.complete();
        });
        final invite = PartyInvite.internet(newPartyKey());
        expect(
          await second.start(['sameeri://sala/${invite.code}'], directory: dir),
          isTrue,
        );
        expect(
          await invalid.start(['sameeri://u/bad/path'], directory: dir),
          isTrue,
        );
        await completer.future.timeout(const Duration(seconds: 4));
        expect(events.map((v) => v.value), ['@mika_7', invite.code]);
        expect(await DesktopLinks().start([], directory: dir), isTrue);
        expect(EriLink.friendTarget('@abc123def456'), 'ABC123DEF456');
        final cache = File('${dir.path}/sameeri-links-v1');
        expect(cache.readAsStringSync(), isNot(contains(invite.room)));
        if (Platform.isLinux) expect(cache.statSync().mode & 63, 0);
        await sub.cancel();
      } finally {
        await Future.wait([first.close(), second.close(), invalid.close()]);
        await dir.delete(recursive: true);
      }
    },
    skip: !Platform.isLinux && !Platform.isWindows,
  );
  test(
    'two simultaneous starts deliver both invitations to one receiver',
    () async {
      final dir = await Directory.systemTemp.createTemp('eri-pair-');
      final clients = [DesktopLinks(), DesktopLinks()];
      try {
        final results = await Future.wait([
          clients.first.start(['sameeri://u/mika_7'], directory: dir),
          clients.last.start(['sameeri://u/luna_88'], directory: dir),
        ]);
        expect(results, unorderedEquals([true, false]));
        final receiver = clients[results.indexOf(false)];
        final links = await receiver.links
            .take(2)
            .toList()
            .timeout(const Duration(seconds: 4));
        expect(
          links.map((l) => l.value),
          unorderedEquals(['@mika_7', '@luna_88']),
        );
      } finally {
        await Future.wait(clients.map((c) => c.close()));
        await dir.delete(recursive: true);
      }
    },
    skip: !Platform.isLinux && !Platform.isWindows,
  );
  test(
    'OAuth screen contains no account tokens, third party scripts or redirects',
    () {
      final page = AccountLogin.returnPage(true, artwork: 'YWJj');
      expect(page, contains('Vuelve a Eri'));
      expect(page, contains('data:image/webp;base64,YWJj'));
      expect(
        page,
        isNot(contains(RegExp('https?:|<script|access_token|refresh_token'))),
      );
      expect(AccountLogin.returnPage(false), contains('Acceso cancelado'));
    },
  );
}
