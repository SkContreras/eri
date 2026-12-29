import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/anime_character_lookup.dart';
import 'package:jiruhub/data/services/character_model_store.dart';
import 'package:jiruhub/data/services/local_character_lookup.dart';
import 'package:jiruhub/data/services/anime_scene_lookup.dart';
import 'package:jiruhub/data/services/anime_scene_sources.dart';
import 'package:jiruhub/data/services/anime_scene_playback.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/views/dialogs/anime_scene_sources_dialog.dart';
import 'package:jiruhub/views/pages/identify_anime_page.dart';

import 'anime_scene_lookup_test.dart' show StubHttpAdapter, jsonResponse;

const _viewer = MethodChannel('sameeri/scene_search_web');
const _character = Key('scene-identify-character');
const _channel = MethodChannel('sameeri/anime_scene_clipboard');
const _preview = Key('scene-image-preview');
const _identify = Key('scene-identify');

class _Device extends LocalCharacterLookup {
  _Device({this.ready = true, this.failureCode})
    : super(File('unused'), CharacterModelStore(Directory('unused')));
  bool ready;
  String? failureCode;
  int installs = 0;
  final frames = <Uint8List>[];

  @override
  bool get installed => ready;

  @override
  Future<void> install(
    CancelToken token,
    void Function(int, int) progress,
  ) async {
    installs++;
    progress(1, 2);
    ready = true;
    progress(2, 2);
  }

  @override
  Future<void> remove() async {
    ready = false;
  }

  @override
  Future<List<CharacterMatch>> search(Uint8List png, CancelToken token) async {
    frames.add(png);
    if (failureCode != null) throw SceneLookupFailure(failureCode!);
    return const [
      CharacterMatch(
        work: 'Local series',
        character: 'Local character',
        uncertain: false,
      ),
    ];
  }
}

class _Picker extends FilePicker {
  FilePickerResult? result;
  Object? error;
  int calls = 0;
  List<String>? extensions;
  bool? requestedBytes;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    void Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    calls++;
    extensions = allowedExtensions;
    requestedBytes = withData;
    if (error != null) throw error!;
    return result;
  }
}

class _Source extends ExtensionService {
  _Source() {
    extension = Extension(
      package: 'scene.test',
      name: 'Test source',
      version: '1',
      author: '',
      lang: 'es',
      license: '',
      type: ExtensionType.bangumi,
      webSite: '',
    );
    isinit = true;
  }
}

ScenePlaybackDestination _destination() => ScenePlaybackDestination(
  package: 'scene.test',
  url: '/anime/73',
  intent: ScenePlaybackIntent(
    anilistId: 73,
    aliases: ['Recognized anime'],
    episode: '5',
    episodeIsAmbiguous: false,
    runtime: _Source(),
    package: 'scene.test',
    url: '/anime/73',
    preference: const SourcePreference(),
    episodeUrl: '/episode/5',
  ),
);

Map<String, Object?> _response() => {
  'error': '',
  'result': [
    {
      'anilist': {
        'id': 73,
        'isAdult': false,
        'title': {'english': 'Recognized anime', 'romaji': 'Anime romaji', 'native': 'アニメ'},
      },
      'episode': 5,
      'from': 120.5,
      'to': 121.5,
      'similarity': .97,
    },
  ],
};

Future<Uint8List> _image([int color = 0xff336699]) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawColor(ui.Color(color), ui.BlendMode.src);
  final picture = recorder.endRecording();
  final image = await picture.toImage(64, 36);
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return Uint8List.fromList(
      data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
  } finally {
    image.dispose();
    picture.dispose();
  }
}

Future<void> _show(
  WidgetTester tester, {
  AnimeSceneLookup? lookup,
  AnimeCharacterLookup? characters,
  LocalCharacterLookup? device,
  AnimeSceneSources? sources,
  Future<void> Function(String title)? openSearch,
  ScenePlaybackResolver? resolve,
  ScenePlaybackNavigation? open,
  GlobalKey<NavigatorState>? navigatorKey,
  double width = 1000,
  double scale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 1000);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      navigatorKey: navigatorKey,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(
        body: IdentifyAnimePage(
          lookup:
              lookup ??
              AnimeSceneLookup(transport: (_, __) async => _response()),
          characterLookup: characters,
          localCharacterLookup: device,
          sourceLookup: sources,
          openSearch: openSearch,
          resolvePlayback: resolve,
          openPlayback: open,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _paste(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await _finishInput(tester);
}

// Native image decoding and file reads need the real event loop. Keep UI
// animations in the test clock and wait only for the bounded input operation.
Future<void> _finishInput(WidgetTester tester) async {
  await tester.pump();
  await tester.runAsync(() async {
    for (var attempt = 0; attempt < 200; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await tester.pump();
      if (find.byKey(const Key('scene-cancel')).evaluate().isEmpty) return;
    }
  });
  await tester.pumpAndSettle(
    const Duration(milliseconds: 100),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 5),
  );
}

Future<void> _recognize(WidgetTester tester) async {
  await _paste(tester);
  await tester.ensureVisible(find.byKey(_identify));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(_identify));
  await tester.pumpAndSettle();
  await tester.scrollUntilVisible(find.byKey(const Key('scene-match-0')), 300);
  await tester.pumpAndSettle();
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late Uint8List png;
  late _Picker picker;
  setUpAll(() async {
    png = await _image();
  });
  setUp(() {
    // file_picker 8 initializes the platform during native registration.
    // Widget tests run in their own isolate without that registration.
    FilePicker.platform = picker = _Picker();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      expect(call.method, 'readImage');
      return png;
    });
  });
  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(_viewer, null);
  });

  Future<void> press(WidgetTester tester, Key key) async {
    final button = find.byKey(key);
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pump();
    // The HTTP adapter drains a multipart stream on the real event loop.
    // Yield to it before advancing only the simulated animation clock.
    for (var i = 0; i < 100; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 60));
      if (find.byType(LinearProgressIndicator).evaluate().isEmpty) break;
    }
    await tester.pumpAndSettle(
      const Duration(milliseconds: 100),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 4),
    );
  }

  AnimeCharacterLookup byCharacter(
    List<String> calls, {
    String work = 'Public show',
    bool empty = false,
    int status = 200,
  }) => AnimeCharacterLookup(
    adapter: StubHttpAdapter((options, body, _) async {
      calls.add(options.method);
      if (options.method == 'GET') {
        return jsonResponse({
          'code': 0,
          'data': [
            {'id': 'example', 'enabled': true},
          ],
        });
      }
      if (body != null) await body.drain<void>();
      return jsonResponse({
        'code': 0,
        'data': [
          if (!empty)
            {
              'not_confident': false,
              'character': [
                {'work': work, 'character': 'A character'},
              ],
            },
        ],
      }, status: status);
    }),
  );

  testWidgets(
    'local is the default, AnimeTrace is opt-in per image and result labels follow the source',
    (tester) async {
      final calls = <String>[], titles = <String>[];
      final device = _Device();
      await _show(
        tester,
        device: device,
        characters: byCharacter(calls),
        lookup: AnimeSceneLookup(
          transport: (_, _) async => fail('unexpected trace upload'),
        ),
        openSearch: (title) async => titles.add(title),
      );
      expect(find.text('On this device'), findsOneWidget);
      await _paste(tester);
      expect(device.frames, isEmpty);
      await press(tester, _character);
      expect(device.frames, hasLength(1));
      expect(find.text('On-device result'), findsOneWidget);
      expect(find.text('Local character'), findsOneWidget);
      expect(find.textContaining('Episode '), findsNothing);
      expect(calls, isEmpty);
      await press(tester, const Key('scene-character-search-0'));
      expect(titles, ['Local series']);
      await press(tester, const Key('scene-character-engine'));
      await press(tester, const Key('scene-engine-animetrace'));
      expect(calls, isEmpty);
      expect(find.text('On-device result'), findsOneWidget);
      await press(tester, _character);
      expect(calls, ['GET', 'POST']);
      expect(find.text('Characters · AnimeTrace'), findsOneWidget);
      expect(find.text('On-device result'), findsNothing);
      await _paste(tester);
      expect(find.text('On this device'), findsOneWidget);
      await press(tester, _character);
      expect(device.frames, hasLength(2));
      expect(calls, ['GET', 'POST']);
    },
  );

  testWidgets('choosing the provider before pasting is explicit and offline recovery stays in Eri',
    (tester) async {
      final calls = <String>[];
      final device = _Device();
      await _show(tester, device: device, characters: byCharacter(calls, status: 503));
      await press(tester, const Key('scene-character-engine'));
      await press(tester, const Key('scene-engine-animetrace'));
      await _paste(tester);
      expect(calls, isEmpty);
      await press(tester, _character);
      expect(find.textContaining('AnimeTrace could not process'), findsOneWidget);
      expect(calls, ['GET', 'POST']);
      expect(device.frames, isEmpty);
      await press(tester, const Key('scene-local-after-limit'));
      expect(find.text('Local character'), findsOneWidget);
      expect(device.frames, hasLength(1));
      expect(calls, ['GET', 'POST']);
    },
  );

  testWidgets(
    'an AnimeTrace limit keeps the local hit and offers an explicit local retry',
    (tester) async {
      final calls = <String>[];
      final device = _Device();
      await _show(
        tester,
        device: device,
        characters: byCharacter(calls, status: 429),
      );
      await _paste(tester);
      await press(tester, _character);
      await press(tester, const Key('scene-character-engine'));
      await press(tester, const Key('scene-engine-animetrace'));
      await press(tester, _character);
      expect(
        find.textContaining('AnimeTrace reached its limit'),
        findsOneWidget,
      );
      expect(find.text('Local character'), findsOneWidget);
      await press(tester, _character);
      expect(calls, ['GET', 'POST']);
      expect(device.frames, hasLength(1));
      await press(tester, const Key('scene-local-after-limit'));
      expect(device.frames, hasLength(2));
      expect(find.textContaining('AnimeTrace reached its limit'), findsNothing);
      expect(find.text('On this device'), findsOneWidget);
    },
  );

  testWidgets(
    'model install does not analyze or upload, uninstall asks before removing',
    (tester) async {
      final device = _Device(ready: false);
      final calls = <String>[];
      await _show(tester, device: device, characters: byCharacter(calls));
      await _paste(tester);
      expect(device.installs, 0);
      expect(find.byKey(_character), findsNothing);
      await press(tester, const Key('scene-download-model'));
      expect(device.installs, 1);
      expect(device.frames, isEmpty);
      expect(find.byKey(_character), findsOneWidget);
      await press(tester, const Key('scene-character-engine'));
      await press(tester, const Key('scene-remove-model'));
      expect(device.installed, isTrue);
      await press(tester, const Key('scene-confirm-remove-model'));
      expect(device.installed, isFalse);
      expect(find.byKey(const Key('scene-download-model')), findsOneWidget);
      expect(calls, isEmpty);
    },
  );

  testWidgets(
    'a failed local search never silently falls back to the network on narrow screens',
    (tester) async {
      final calls = <String>[];
      final device = _Device(failureCode: 'localUnavailable');
      await _show(
        tester,
        device: device,
        width: 360,
        scale: 1.5,
        characters: byCharacter(calls),
      );
      await _paste(tester);
      await press(tester, _character);
      expect(find.textContaining('No image was uploaded'), findsOneWidget);
      expect(device.frames, hasLength(1));
      expect(calls, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'crop and undo affect only the visible frame, drop stale results and never upload',
    (tester) async {
      final device = _Device();
      final calls = <String>[];
      await _show(tester, device: device, characters: byCharacter(calls));
      await _paste(tester);
      await press(tester, _character);
      expect(find.text('Local character'), findsOneWidget);
      await press(tester, const Key('scene-crop'));
      final area = tester.getRect(find.byKey(const Key('scene-crop-area')));
      final apply = find.byKey(const Key('scene-crop-apply'));
      expect(tester.widget<FilledButton>(apply).onPressed, isNull);
      await tester.dragFrom(
        area.topLeft + Offset(area.width * .2, area.height * .2),
        Offset(area.width * .5, area.height * .5),
      );
      await tester.pumpAndSettle();
      await tester.tap(apply);
      await _finishInput(tester);
      expect(find.text('Local character'), findsNothing);
      await press(tester, _character);
      final dims = ByteData.sublistView(device.frames.last);
      expect(dims.getUint32(16), inInclusiveRange(31, 34));
      expect(dims.getUint32(20), inInclusiveRange(17, 20));
      await press(tester, const Key('scene-undo-crop'));
      await press(tester, _character);
      expect(device.frames.last, same(device.frames.first));
      expect(calls, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a character search works inside Eri without trace, credentials or an external page',
    (tester) async {
      final calls = <String>[];
      final titles = <String>[];
      await _show(
        tester,
        characters: byCharacter(calls),
        lookup: AnimeSceneLookup(
          transport: (_, __) async => fail('unexpected trace upload'),
        ),
        openSearch: (title) async {
          titles.add(title);
        },
      );
      expect(
        tester.widget<FilledButton>(find.byKey(_character)).onPressed,
        isNull,
      );
      await _paste(tester);
      expect(calls, isEmpty);
      await press(tester, _character);
      expect(calls, ['GET', 'POST']);
      expect(find.text('Public show'), findsOneWidget);
      expect(find.text('A character'), findsOneWidget);
      expect(find.textContaining('Episode '), findsNothing);
      expect(find.text('Watch episode'), findsNothing);
      expect(find.text('API key'), findsNothing);
      expect(titles, isEmpty);
      await press(tester, const Key('scene-character-search-0'));
      expect(titles, ['Public show']);
      await _paste(tester);
      expect(find.text('A character'), findsNothing);
      expect(calls, ['GET', 'POST']);
    },
  );

  testWidgets(
    'character results reuse exact local aliases and keep the scene result',
    (tester) async {
      final calls = <String>[];
      final titles = <String>[];
      await _show(
        tester,
        characters: byCharacter(calls, work: 'アニメ'),
        openSearch: (title) async {
          titles.add(title);
        },
      );
      await _recognize(tester);
      expect(calls, isEmpty);
      await press(tester, _character);
      expect(find.text('A character'), findsOneWidget);
      expect(find.text('Recognized anime'), findsOneWidget);
      await press(tester, const Key('scene-character-search-0'));
      expect(titles, ['Anime romaji']);
      expect(calls, ['GET', 'POST']);
    },
  );

  testWidgets('failure is actionable and never retries with another engine', (
    tester,
  ) async {
    final calls = <String>[];
    var traces = 0;
    await _show(
      tester,
      characters: byCharacter(calls, status: 429),
      lookup: AnimeSceneLookup(
        transport: (_, __) async {
          traces++;
          return _response();
        },
      ),
    );
    await _paste(tester);
    await press(tester, _character);
    expect(
      find.textContaining('AnimeTrace reached its limit'),
      findsOneWidget,
    );
    expect(calls, ['GET', 'POST']);
    expect(traces, 0);
    await press(tester, _identify);
    expect(traces, 1);
    expect(find.text('Recognized anime'), findsOneWidget);
  });

  testWidgets(
    'empty character response shows a useful message on narrow layouts',
    (tester) async {
      await _show(
        tester,
        width: 360,
        scale: 1.5,
        characters: byCharacter([], empty: true),
      );
      await _paste(tester);
      await press(tester, _character);
      expect(find.textContaining('No characters recognized'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'IQDB can search and edit a title without credentials or leaving Eri',
    (tester) async {
      final titles = <String>[];
      final calls = <String>[];
      final lookup = AnimeSceneSources(
        adapter: StubHttpAdapter((options, body, _) async {
          calls.add(options.uri.host);
          if (body != null) await body.drain<void>();
          return ResponseBody.fromString('''
        <div id="pages"><table><tr><td><a href="https://example.org/1">
        <img title="Rating: s Tags: person_(a_show) a_show"></a>
        </td></tr><tr><td>94% similarity</td></tr></table></div>''', 200);
        }),
      );
      await _show(
        tester,
        sources: lookup,
        openSearch: (title) async {
          titles.add(title);
        },
      );
      await _paste(tester);
      await press(tester, const Key('scene-source-iqdb'));
      expect(calls, isEmpty);
      expect(find.text('API key'), findsNothing);
      await press(tester, const Key('scene-source-submit'));
      expect(calls, ['iqdb.org']);
      final field = find.byKey(const Key('scene-source-title'));
      expect(tester.widget<TextField>(field).controller?.text, 'a show');
      await tester.enterText(field, 'Updated show');
      await press(tester, const Key('scene-source-catalog'));
      expect(titles, ['Updated show']);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byKey(_preview), findsOneWidget);
    },
  );

  testWidgets(
    'Linux opens public sites only by explicit choice and returns their typed title',
    (tester) async {
      final titles = <String>[];
      final calls = <String>[];
      binding.defaultBinaryMessenger.setMockMethodCallHandler(_viewer, (
        call,
      ) async {
        expect(call.method, 'open');
        final arguments = call.arguments as Map<Object?, Object?>;
        expect(arguments.keys, unorderedEquals(['source', 'frame', 'spanish']));
        expect((arguments['frame'] as Uint8List).take(4), [137, 80, 78, 71]);
        calls.add(arguments['source'] as String);
        return '  Example show  ';
      });
      await _show(
        tester,
        openSearch: (title) async {
          titles.add(title);
        },
      );
      await _paste(tester);
      for (final source in ['sauce', 'yandex']) {
        await press(tester, Key('scene-source-$source'));
        expect(calls, hasLength(titles.length));
        expect(find.text('API key'), findsNothing);
        expect(find.text('Open in external browser'), findsNothing);
        await press(tester, const Key('scene-source-embedded'));
        expect(calls.last, source);
        expect(titles.last, 'Example show');
        expect(find.byType(AlertDialog), findsNothing);
      }
      expect(calls, ['sauce', 'yandex']);
      expect(titles, hasLength(2));
    },
    skip: !Platform.isLinux,
  );

  testWidgets(
    'web view cancellation and a missing plugin keep the preview and do not navigate',
    (tester) async {
      await _show(
        tester,
        openSearch: (title) async => fail('unexpected search'),
      );
      await _paste(tester);
      await press(tester, const Key('scene-source-sauce'));
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        _viewer,
        (_) async => null,
      );
      await press(tester, const Key('scene-source-embedded'));
      expect(find.byType(AlertDialog), findsOneWidget);
      binding.defaultBinaryMessenger.setMockMethodCallHandler(_viewer, null);
      await press(tester, const Key('scene-source-embedded'));
      expect(find.textContaining('Could not open the viewer'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.byKey(_preview), findsOneWidget);
    },
    skip: !Platform.isLinux,
  );

  testWidgets(
    'the Linux viewer receives only the selected frame for this clip',
    (tester) async {
      final second = await tester.runAsync(() => _image(0xff119922));
      final frames = [png, second!];
      final sent = <Uint8List>[];
      binding.defaultBinaryMessenger.setMockMethodCallHandler(_viewer, (
        call,
      ) async {
        final args = call.arguments as Map<Object?, Object?>;
        expect(args['spanish'], isTrue);
        sent.add(args['frame'] as Uint8List);
        return null;
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AnimeSceneSourcesDialog(
              source: SceneSource.yandex,
              frames: frames,
              initialFrame: 1,
              spanish: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(sent, isEmpty);
      await press(tester, const Key('scene-source-embedded'));
      await press(tester, const Key('source-frame-0'));
      expect(sent, hasLength(1));
      await press(tester, const Key('scene-source-embedded'));
      expect(sent, hasLength(2));
      expect(sent.first, orderedEquals(second));
      expect(sent.last, orderedEquals(png));
    },
    skip: !Platform.isLinux,
  );

  testWidgets(
    'a cancelled character lookup cannot replace the scene with a late answer',
    (tester) async {
      final started = Completer<void>();
      final result = Completer<ResponseBody>();
      final characters = AnimeCharacterLookup(
        adapter: StubHttpAdapter((options, body, _) async {
          if (options.method == 'GET') {
            return jsonResponse({
              'code': 0,
              'data': [
                {'id': 'example', 'enabled': true},
              ],
            });
          }
          if (body != null) await body.drain<void>();
          started.complete();
          return result.future;
        }),
      );
      await _show(tester, characters: characters);
      await _recognize(tester);
      await tester.ensureVisible(find.byKey(_character));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_character));
      for (var i = 0; i < 100 && !started.isCompleted; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 30));
      }
      expect(started.isCompleted, isTrue);
      await tester.ensureVisible(find.byKey(const Key('scene-cancel')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('scene-cancel')));
      result.complete(
        jsonResponse({
          'code': 0,
          'data': [
            {
              'not_confident': false,
              'character': [
                {'work': 'Stale', 'character': 'Too late'},
              ],
            },
          ],
        }),
      );
      await _finishInput(tester);
      expect(find.text('Too late'), findsNothing);
      expect(find.text('Recognized anime'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byKey(_character)).onPressed,
        isNotNull,
      );
    },
  );

  testWidgets('reverse engines are opt-in and leave trace results intact', (tester) async {
    var sent = 0;
    await _show(tester, lookup: AnimeSceneLookup(transport: (bytes, token) async {
      sent++;
      return _response();
    }));
    expect(find.text('IQDB'), findsNothing);
    await _recognize(tester);
    for (final label in ['Yandex Visual Search', 'SauceNAO', 'IQDB']) {
      await tester.ensureVisible(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
    }
    expect(sent, 1);
    expect(find.text('Recognized anime'), findsOneWidget);
  });

  testWidgets('Ctrl+V previews locally, Identify returns a clickable anime and episode', (tester) async {
    var requests = 0;
    SceneMatch? resolved;
    ScenePlaybackDestination? opened;
    final destination = _destination();
    await _show(
      tester,
      lookup: AnimeSceneLookup(
        transport: (bytes, _) async {
          requests++;
          expect(bytes.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
          return _response();
        },
      ),
      resolve: (match, {required current, cancellation}) async {
        expect(current(), isTrue);
        resolved = match;
        return destination;
      },
      open: (_, value) async {
        opened = value;
      },
    );
    expect(tester.widget<FilledButton>(find.byKey(_identify)).onPressed, isNull);
    await _paste(tester);
    expect(find.byKey(_preview), findsOneWidget);
    expect(requests, 0, reason: 'Pasting must not upload before Identify.');
    await tester.tap(find.byKey(_identify));
    await tester.pumpAndSettle();
    expect(requests, 1);
    await tester.ensureVisible(find.text('Recognized anime'));
    await tester.tap(find.text('Recognized anime'));
    await tester.pumpAndSettle();
    expect(resolved?.anilistId, 73);
    expect(resolved?.episode, '5');
    expect(resolved?.searchAliases, contains('アニメ'));
    expect(opened, same(destination));
    expect(opened?.intent.episodeUrl, '/episode/5');
    expect(tester.takeException(), isNull);
  });

  testWidgets('selecting a local downloaded image normalizes it and restores paste focus', (tester) async {
    final directory = Directory.systemTemp.createTempSync('eri-scene-picker-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final file = File('${directory.path}/capture.png')..writeAsBytesSync(png);
    picker.result = FilePickerResult([PlatformFile(name: 'capture.png', path: file.path, size: png.length)]);
    await _show(tester);
    await tester.tap(find.byKey(const Key('scene-select-image')));
    await _finishInput(tester);
    expect(picker.calls, 1);
    expect(picker.extensions, containsAll(['jpg', 'png', 'webp', 'bmp']));
    expect(picker.requestedBytes, isFalse);
    expect(find.byKey(_preview), findsOneWidget);
    var clipboardCalls = 0;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (_) async {
      clipboardCalls++;
      return png;
    });
    await _paste(tester);
    expect(clipboardCalls, 1);
    expect(find.byKey(_preview), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('picker bytes work without a local path and cancelling keeps the preview', (tester) async {
    picker.result = FilePickerResult([PlatformFile(name: 'capture.png', bytes: png, size: png.length)]);
    await _show(tester);
    await tester.tap(find.byKey(const Key('scene-select-image')));
    await _finishInput(tester);
    expect(find.byKey(_preview), findsOneWidget);
    picker.result = null;
    await tester.tap(find.byKey(const Key('scene-select-image')));
    await _finishInput(tester);
    expect(find.byKey(_preview), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(_identify)).onPressed, isNotNull);
  });

  testWidgets('Linux uses the native chooser if desktop picker programs are missing', (tester) async {
    final directory = Directory.systemTemp.createTempSync('eri-scene-native-picker-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final file = File('${directory.path}/capture.png')..writeAsBytesSync(png);
    picker.error = StateError('No zenity, kdialog or qarma');
    var nativeCalls = 0;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      expect(call.method, 'pickImage');
      nativeCalls++;
      return file.path;
    });
    await _show(tester);
    await tester.tap(find.byKey(const Key('scene-select-image')));
    await _finishInput(tester);
    expect(nativeCalls, 1);
    expect(find.byKey(_preview), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(_identify)).onPressed, isNotNull);
  }, skip: !Platform.isLinux);

  testWidgets('clipboard size and empty errors remain distinct and retryable', (tester) async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _channel,
      (_) async => throw PlatformException(code: 'image_size'),
    );
    await _show(tester);
    await _paste(tester);
    expect(find.textContaining('Image too large'), findsOneWidget);
    expect(find.textContaining('No image in the clipboard'), findsNothing);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (_) async => null);
    await _paste(tester);
    expect(find.textContaining('No image in the clipboard'), findsOneWidget);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (_) async => png);
    await _paste(tester);
    expect(find.byKey(_preview), findsOneWidget);
    expect(find.textContaining('No image in the clipboard'), findsNothing);
  });

  testWidgets('card and play button cannot start duplicate source lookups', (tester) async {
    final pending = Completer<ScenePlaybackDestination?>();
    var resolutions = 0, navigations = 0;
    await _show(
      tester,
      resolve: (match, {required current, cancellation}) {
        resolutions++;
        return pending.future;
      },
      open: (_, __) async {
        navigations++;
      },
    );
    await _recognize(tester);
    await tester.tap(find.byKey(const Key('scene-watch-0')));
    await tester.pump();
    await tester.tap(find.text('Recognized anime'));
    await tester.tap(find.byKey(const Key('scene-watch-0')));
    expect(resolutions, 1);
    pending.complete(_destination());
    await tester.pumpAndSettle();
    expect(navigations, 1);
  });

  testWidgets('cancelling source lookup rejects a late destination', (tester) async {
    final pending = Completer<ScenePlaybackDestination?>();
    ({bool Function() current, DiscoverCancellation? cancellation})? pendingState;
    var navigations = 0;
    await _show(
      tester,
      resolve: (match, {required current, cancellation}) {
        pendingState = (current: current, cancellation: cancellation);
        return pending.future;
      },
      open: (_, __) async {
        navigations++;
      },
    );
    await _recognize(tester);
    await tester.tap(find.text('Recognized anime'));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('scene-cancel')));
    await tester.tap(find.byKey(const Key('scene-cancel')));
    await tester.pump();
    expect(pendingState!.current(), isFalse);
    expect(pendingState!.cancellation?.cancelled, isTrue);
    pending.complete(_destination());
    await tester.pumpAndSettle();
    expect(navigations, 0);
    expect(find.byKey(const Key('scene-match-0')), findsOneWidget);
  });

  testWidgets('a source lookup cannot navigate after another route takes focus', (tester) async {
    final pending = Completer<ScenePlaybackDestination?>();
    final navigator = GlobalKey<NavigatorState>();
    var navigations = 0;
    await _show(
      tester,
      navigatorKey: navigator,
      resolve: (_, {required current, cancellation}) => pending.future,
      open: (_, __) async {
        navigations++;
      },
    );
    await _recognize(tester);
    await tester.tap(find.text('Recognized anime'));
    await tester.pump();
    unawaited(
      navigator.currentState!.push<void>(MaterialPageRoute(builder: (_) => const Scaffold(body: Text('Another page')))),
    );
    await tester.pump();
    pending.complete(_destination());
    await tester.pumpAndSettle();
    expect(navigations, 0);
    expect(find.text('Another page'), findsOneWidget);
  });

  testWidgets('leaving during recognition discards a late provider response', (tester) async {
    final pending = Completer<Object?>();
    await _show(tester, lookup: AnimeSceneLookup(transport: (_, __) => pending.future));
    await _paste(tester);
    await tester.tap(find.byKey(_identify));
    await tester.pump();
    await tester.pumpWidget(const MaterialApp(home: Text('Closed')));
    pending.complete(_response());
    await tester.pumpAndSettle();
    expect(find.text('Closed'), findsOneWidget);
    expect(find.text('Recognized anime'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('no verified source leaves the result and a manual search action', (tester) async {
    await _show(tester, resolve: (_, {required current, cancellation}) async => null);
    await _recognize(tester);
    await tester.tap(find.text('Recognized anime'));
    await tester.pumpAndSettle();
    expect(find.textContaining('No verified source was found'), findsOneWidget);
    expect(find.byKey(const Key('scene-match-0')), findsOneWidget);
    expect(find.text('Search by title'), findsOneWidget);
  });

  testWidgets('narrow layout and large text keep image inputs and result usable', (tester) async {
    await _show(tester, width: 360, scale: 1.5, resolve: (_, {required current, cancellation}) async => null);
    await _recognize(tester);
    expect(find.text('Recognized anime'), findsOneWidget);
    expect(find.byKey(const Key('scene-watch-0')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
