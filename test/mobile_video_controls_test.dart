import 'package:dlna_dart/dlna.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:media_kit/media_kit.dart';
import 'package:jiruhub/controllers/watch/video_controller.dart';
import 'package:jiruhub/views/pages/watch/video/video_player_mobile_controls.dart';
import 'package:jiruhub/views/pages/watch/video/video_player_sidebar.dart';
import 'package:jiruhub/services/media/viewer_options.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

class _Settings extends Fake implements Box<dynamic> {
  @override
  dynamic get(dynamic key, {dynamic defaultValue}) =>
      key == SettingKey.language ? 'es' : defaultValue;
}

class _Streams extends Fake implements PlayerStream {
  @override
  Stream<double> get volume => const Stream.empty();
  @override
  Stream<Duration> get buffer => const Stream.empty();
  @override
  Stream<bool> get buffering => const Stream.empty();
}

class _Player extends Fake implements Player {
  @override
  final stream = _Streams();
  @override
  final state = const PlayerState();
  double? changed;
  @override
  Future<void> setVolume(double v) async {
    changed = v;
  }
}

class _Controls extends Fake implements VideoPlayerController {
  @override
  final _Player player = _Player();
  @override
  final viewer = const ViewerOptions().obs;
  @override
  final isFullScreen = false.obs;
  @override
  final isPlaying = false.obs;
  @override
  final segmented = false;
  @override
  final partySupported = false;
  @override
  final canControlPlayback = true;
  @override
  final dlnaDevice = Rx<DLNADevice?>(null);
  @override
  final index = 0.obs;
  @override
  final title = 'Sousou no Frieren';
  @override
  final playList = [ExtensionEpisode(name: 'Episodio 1', url: 'test')];
  @override
  final nativeStyledSubtitles = true.obs;
  @override
  final showSidebar = false.obs;
  @override
  final serverFailedMessage = ''.obs;
  @override
  final isGettingWatchData = false.obs;
  @override
  final error = ''.obs;
  @override
  final currentQuality = '1920×1080'.obs;
  @override
  final currentSpeed = 1.0.obs;
  @override
  final speedList = [1.0, 1.25, 1.5, 2.0];
  @override
  final torrentMediaFileList = <String>[].obs;
  @override
  final duration = const Duration(minutes: 24).obs;
  @override
  final position = const Duration(seconds: 85).obs;
  @override
  final availableServers = <String, String>{'SUB': 'test'}.obs;
  @override
  Null get episodeDiscussion => null;
  @override
  Map<KeyboardKey, VoidCallback> get keyboardShortcuts => {
    LogicalKeyboardKey.space: playOrPause,
  };
  int step = 0;
  SidebarTab? tab;
  @override
  VoidCallback get choosePrevious =>
      () => step--;
  @override
  VoidCallback get chooseNext =>
      () => step++;
  @override
  Future<void> playOrPause() async {
    isPlaying.toggle();
  }

  @override
  Future<void> toggleFullscreen() async {
    isFullScreen.toggle();
  }

  @override
  void toggleSideBar(SidebarTab t) {
    tab = t;
  }

  @override
  void chooseSpeed(double value) {
    currentSpeed.value = value;
  }

  @override
  Future<void> seek(Duration value) async {
    position.value = value;
  }
}

void main() {
  testWidgets('touch and keyboard controls adapt to the actual video width', (
    t,
  ) async {
    JiruHubStorage.settings = _Settings();
    addTearDown(() => t.binding.setSurfaceSize(null));
    final c = _Controls();
    for (final w in [
      256.0,
      296.0,
      320.0,
      355.0,
      398.0,
      480.0,
      504.0,
      539.0,
      610.0,
      712.0,
      1024.0,
    ]) {
      await t.binding.setSurfaceSize(Size(w, w * 9 / 16));
      await t.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(body: VideoPlayerMobileControls(controller: c)),
        ),
      );
      await t.pump();
      expect(t.takeException(), isNull, reason: 'width $w');
      expect(find.text('1:25'), findsOneWidget);
      expect(find.text('24:00'), findsOneWidget);
      expect(find.byIcon(Icons.playlist_play_rounded), findsOneWidget);
      if (w >= 504) expect(find.text('1920×1080'), findsOneWidget);
    }
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.pump();
    expect(c.isPlaying.value, isTrue);
    await t.tap(find.byIcon(Icons.pause_rounded));
    await t.tap(find.byIcon(Icons.skip_next_rounded));
    await t.pump();
    expect(c.step, 1);
    expect(c.isPlaying.value, isFalse);
    await t.tap(find.byIcon(Icons.skip_previous_rounded));
    expect(c.step, 0);
    await t.tap(find.byIcon(Icons.subtitles_outlined));
    expect(c.tab, SidebarTab.tracks);
    await t.tap(find.text('1920×1080'));
    expect(c.tab, SidebarTab.qualitys);
    await t.tap(find.byIcon(Icons.fullscreen_rounded));
    await t.pump();
    expect(c.isFullScreen.value, isTrue);
    await t.tap(find.byIcon(Icons.volume_up_rounded));
    expect(c.player.changed, 0);
    await t.tap(find.text('1.0×'));
    await t.pumpAndSettle();
    await t.tap(find.text('1.5×'));
    await t.pumpAndSettle();
    expect(c.currentSpeed.value, 1.5);
    c.viewer.value = const ViewerOptions(delay: 5, dim: 35);
    await t.pump(const Duration(seconds: 4));
    expect(find.byType(MobileTransportBar), findsOneWidget);
    await t.pump(const Duration(seconds: 2));
    expect(find.byType(MobileTransportBar), findsNothing);
    await t.tapAt(const Offset(220, 200));
    await t.pump(const Duration(milliseconds: 350));
    await t.pumpAndSettle();
    expect(find.byType(MobileTransportBar), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
}
