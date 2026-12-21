import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart' show BoolExtension, RxT;
import 'package:jiruhub/controllers/watch/video_controller.dart';
import 'package:jiruhub/views/pages/watch/video/video_player_sidebar.dart';
import 'package:jiruhub/views/tv/tv_player_controls.dart';

// Exercise Eri's actual TV overlay and hardware events without playing media.
class _Controller extends Fake implements VideoPlayerController {
  @override
  final title = 'Prueba de mando';
  @override
  final nativeReady = true.obs;
  @override
  final showSidebar = false.obs;
  @override
  final isPlaying = true.obs;
  @override
  final nativeStyledSubtitles = true.obs;
  @override
  final isFullScreen = true.obs;
  @override
  final duration = const Duration(seconds: 60).obs;
  @override
  final position = const Duration(seconds: 7).obs;
  @override
  int? get previousIndex => null;
  @override
  int? get nextIndex => 2;
  int toggles = 0;
  int next = 0;
  SidebarTab? opened;
  @override
  VoidCallback? get chooseNext => () {
    next++;
  };
  @override
  Future<void> toggleFullscreen() async {
    isFullScreen.value = !isFullScreen.value;
  }

  @override
  void toggleSideBar(SidebarTab tab) {
    opened = tab;
    showSidebar.value = true;
  }

  @override
  Future<void> playOrPause() async {
    toggles++;
    isPlaying.value = !isPlaying.value;
  }

  @override
  Future<void> seek(Duration duration) async {
    position.value = duration;
  }
}

void main() {
  testWidgets(
    'El reproductor distingue las flechas del video y las de los botones',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(960, 540));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final controller = _Controller();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: TvPlayerControls(controller: controller)),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> key(LogicalKeyboardKey k) async {
        await tester.sendKeyEvent(k);
        await tester.pumpAndSettle();
      }

      expect(FocusManager.instance.primaryFocus?.debugLabel, 'Video en TV');
      await key(LogicalKeyboardKey.select);
      expect(controller.isPlaying.value, isFalse);
      expect(controller.toggles, 1);
      await key(LogicalKeyboardKey.mediaPlay);
      await key(LogicalKeyboardKey.mediaPlay);
      expect(controller.toggles, 2);
      await key(LogicalKeyboardKey.arrowLeft);
      expect(controller.position.value, Duration.zero);
      await key(LogicalKeyboardKey.arrowRight);
      expect(controller.position.value, const Duration(seconds: 10));
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text(controller.title), findsNothing);
      await key(LogicalKeyboardKey.arrowDown);
      expect(find.text(controller.title), findsOneWidget);
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'Opciones del video',
      );
      await key(LogicalKeyboardKey.arrowRight);
      expect(controller.position.value, const Duration(seconds: 10));
      await key(LogicalKeyboardKey.select);
      expect(controller.position.value, const Duration(seconds: 20));
      await key(LogicalKeyboardKey.arrowUp);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'Video en TV');
      await key(LogicalKeyboardKey.mediaTrackNext);
      expect(controller.next, 1);
      await key(LogicalKeyboardKey.contextMenu);
      expect(controller.opened, SidebarTab.settings);
      expect(controller.showSidebar.value, isTrue);
      await key(LogicalKeyboardKey.select);
      expect(controller.toggles, 2);
      controller.showSidebar.value = false;
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'Video en TV');
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );
}
