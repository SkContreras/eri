import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/community/links.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/views/community/discord_share.dart';
import 'package:jiruhub/views/community/forum_actions.dart';

const chat = 'https://discord.com/channels/@me/123456789012345678';
const message = 'Private invitation for testing';

void main() {
  test('only private Discord chat or message links are accepted', () {
    for (final link in [chat, '$chat/', ' $chat/234567890123456789 ']) {
      expect(discordChat(link).toString(), chat);
    }
    for (final link in [
      chat.replaceFirst('https', 'http'),
      chat.replaceFirst('discord.com', 'discord.com.example.org'),
      chat.replaceFirst('discord.com', 'discord.com@example.org'),
      chat.replaceFirst('@me', '123456789012345678'),
      'https://discord.com/channels/@me/5',
      '$chat?q=email',
      '$chat#secret',
      '$chat/../anywhere',
      '$chat/123456789012345678/123456789012345678',
      'sameeri://sala/test',
    ]) {
      expect(discordChat(link), isNull, reason: link);
    }
  });

  String? copied, notice;
  Uri? opened;
  bool valid = true, canCopy = true, canOpen = true;

  Future<void> tap(WidgetTester tester, String text) async {
    final target = find.text(text);
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> setup(WidgetTester tester, {EriLink? anime}) async {
    valid = canCopy = canOpen = true;
    copied = notice = null;
    opened = null;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        if (!canCopy) throw PlatformException(code: 'denied');
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(
              onPressed: () async {
                if (anime != null) {
                  await shareCommunityLink(ctx, Community(), anime, true);
                  return;
                }
                notice = await shareViaDiscord(
                  ctx,
                  message: message,
                  es: true,
                  stillValid: () => valid,
                  openExternal: (uri) async {
                    opened = uri;
                    return canOpen;
                  },
                );
              },
              child: const Text('Start'),
            ),
          ),
        ),
      ),
    );
    await tap(tester, 'Start');
  }

  testWidgets('direct mode opens just the chat after explicit confirmation', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 460);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await setup(tester);
    await tap(tester, 'Ya tengo el enlace del chat');
    await tester.enterText(find.byType(TextField), 'https://example.org');
    await tester.pumpAndSettle();
    expect(find.textContaining('Usa un enlace'), findsOneWidget);
    await tap(tester, 'Copiar y abrir chat');
    expect(opened, isNull);
    expect(copied, isNull);
    await tester.enterText(find.byType(TextField), '$chat/234567890123456789');
    await tester.pumpAndSettle();
    await tap(tester, 'Copiar y abrir chat');
    expect(opened.toString(), chat);
    expect(copied, message);
    expect(notice, contains('Invitación copiada.'));
  });

  testWidgets('cancel keeps the clipboard and browser untouched', (
    tester,
  ) async {
    await setup(tester);
    await tester.tap(find.byTooltip('Cancelar'));
    await tester.pumpAndSettle();
    expect(copied, isNull);
    expect(opened, isNull);
    expect(notice, isNull);
  });

  testWidgets('an expired invitation is never copied or opened', (
    tester,
  ) async {
    await setup(tester);
    valid = false;
    await tap(tester, 'Copiar y abrir Discord');
    expect(copied, isNull);
    expect(opened, isNull);
    expect(notice, contains('ya no está activa'));
  });

  testWidgets('clipboard failure never leaves the app', (tester) async {
    await setup(tester);
    canCopy = false;
    await tap(tester, 'Copiar y abrir Discord');
    expect(opened, isNull);
    expect(notice, contains('No se pudo copiar'));
  });

  testWidgets('a failed launch still allows pasting the invitation', (
    tester,
  ) async {
    await setup(tester);
    canOpen = false;
    await tap(tester, 'Copiar y abrir Discord');
    expect(copied, message);
    expect(notice, contains('Abre Discord'));
  });

  testWidgets(
    'anime sharing copies the actual episode URL, without opening Discord',
    (tester) async {
      const anime = EriLink(
        EriDestination.anime,
        'Kubo & Mob',
        animeId: 148969,
        episode: 3,
      );
      await setup(tester, anime: anime);
      await tap(tester, 'Compartir por Discord');
      expect(find.text(anime.value), findsOneWidget);
      await tap(tester, 'Solo copiar');
      expect(copied, anime.shareUrl);
      expect(copied, contains('/anime/148969/3?q=Kubo%20%26%20Mob'));
      expect(find.textContaining('Enlace copiado.'), findsOneWidget);
    },
  );
}
