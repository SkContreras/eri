import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/watch/video_controller.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/views/pages/watch/video/video_source_status.dart';

class _Controller extends Fake implements VideoPlayerController {
  @override
  final error = 'Test transport error'.obs;

  @override
  final isGettingWatchData = false.obs;

  @override
  final isFullScreen = true.obs;

  @override
  final runtime = ExtensionService()
    ..extension = Extension(
      package: 'test.video',
      author: 'fixture',
      version: '1',
      lang: 'es',
      license: '',
      type: ExtensionType.bangumi,
      webSite: 'https://example.invalid',
      name: 'Very long source name ' * 8,
    );

  int retries = 0;

  @override
  Future<void> play() async {
    retries++;
    isGettingWatchData.value = true;
    error.value = '';
  }
}

void main() {
  for (final mobile in [false, true]) {
    testWidgets(
      'closing a ${mobile ? 'mobile' : 'desktop'} diagnostic preserves the video route and retry action',
      (tester) async {
        final controller = _Controller();
        final body = Center(
          child: SizedBox(
            width: 240,
            child: VideoSourceStatus(controller: controller, mobile: mobile),
          ),
        );
        await tester.pumpWidget(
          mobile
              ? MaterialApp(home: Scaffold(body: body))
              : fluent.FluentApp(home: body),
        );
        await tester.tap(find.text('common.error-message'));
        await tester.pumpAndSettle();
        expect(find.byType(SelectableText), findsOneWidget);
        await tester.tap(find.text('common.close'));
        await tester.pumpAndSettle();
        expect(find.byType(SelectableText), findsNothing);
        expect(controller.isFullScreen.value, isTrue);
        expect(controller.retries, 0);
        await tester.tap(find.text('common.retry'));
        await tester.pumpAndSettle();
        expect(controller.retries, 1);
        expect(find.text('video.getting-streamlink'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
