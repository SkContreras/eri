import 'dart:convert';
import 'dart:io';

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/achievements/catalog.dart';
import 'package:jiruhub/services/achievements/medal_book.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/services/profiles/vault.dart';
import 'package:jiruhub/views/achievements/showcase.dart';
import 'package:jiruhub/views/community/profile_art.dart';
import 'package:jiruhub/views/community/profile_editor.dart';

class _OfflineCommunity extends Community {
  final edits = <Json>[];
  @override
  Future<bool> act(String action, [Json args = const {}]) async {
    expect(action, 'edit');
    edits.add(args);
    return true;
  }
}

void main() {
  testWidgets(
    'an achievement cover stays a draft until the owner saves the profile',
    (tester) async {
      final book = MedalBook.shared;
      final now = DateTime(2026, 12, 25, 7);
      book.start(null, (_) async {}, now: now);
      var ms = 0;
      final player = MedalPlayback(
        book,
        milliseconds: () => ms,
        now: () => now,
      );
      final id = episodeStamp(
        package: 'local',
        detail: 'private',
        group: 1,
        locator: 'episode',
      );
      for (var n = 0; n <= 82; n++) {
        ms += 1000;
        player.sample(id, n, 100);
      }
      book
        ..pin(Prize.matinee)
        ..pin(Prize.pilot)
        ..feature(Prize.pilot)
        ..decorate(Scenery.bloom);
      final c = _OfflineCommunity()
        ..name = 'Luna'
        ..code = '000000000001'
        ..card = {
          'name': 'Luna',
          'alias': 'luna_9',
          'avatar': 'a3',
          'cover': 'c2',
          'revision': 9,
          'favorites': ['Eri'],
          'bio': 'Hola',
        };
      var saves = 0;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(460, 824);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProfileEditor(es: true, community: c, onSaved: () => saves++),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final choose = find.text('Elegir portada de logros');
      await tester.ensureVisible(choose);
      await tester.pumpAndSettle();
      await tester.tap(choose);
      await tester.pumpAndSettle();
      expect(find.byType(MedalShowcase), findsOneWidget);
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byType(ProfileHeader),
        -160,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<ProfileHeader>(find.byType(ProfileHeader)).cover,
        isNull,
      );
      await tester.ensureVisible(choose);
      await tester.pumpAndSettle();
      await tester.tap(choose);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Usar portada'));
      for (
        var i = 0;
        i < 40 && find.byType(MedalShowcase).evaluate().isNotEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pumpAndSettle();
      }
      expect(find.byType(MedalShowcase), findsNothing);
      await tester.scrollUntilVisible(
        find.byType(ProfileHeader),
        -160,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      final bytes = tester
          .widget<ProfileHeader>(find.byType(ProfileHeader))
          .cover!;
      expect(bytes.length, lessThanOrEqualTo(960000));
      expect(c.edits, isEmpty);
      expect(c.card['cover'], 'c2');
      final save = find.text('Guardar perfil');
      await tester.scrollUntilVisible(
        save,
        160,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(save);
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(saves, 1);
      final patch = c.edits.single;
      expect(patch['cover'], 'png:${base64Encode(bytes)}');
      expect(patch['revision'], 9);
      expect(patch['favorites'], ['Eri']);
      expect(patch['alias'], 'luna_9');
      expect(patch['bio'], 'Hola');
      expect(patch.keys.toSet(), {
        'name',
        'bio',
        'alias',
        'favorites',
        'revision',
        'discoverable',
        'cover',
      });
      final output = Platform.environment['ERI_MEDAL_PREVIEWS'];
      if (output != null) {
        final header = GlobalKey();
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: RepaintBoundary(
                key: header,
                child: ProfileHeader(c.card, cover: bytes),
              ),
            ),
          ),
        );
        await tester.runAsync(() async {
          for (final image in tester.widgetList<Image>(find.byType(Image))) {
            await precacheImage(image.image, header.currentContext!);
          }
        });
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          final boundary =
              header.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: 2);
          try {
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            await File(
              '$output/Perfil.png',
            ).writeAsBytes(data!.buffer.asUint8List());
          } finally {
            image.dispose();
          }
        });
      }
      expect(tester.takeException(), isNull);
    },
  );
}
