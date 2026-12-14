import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/extension/extension_repo_controller.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/views/pages/extension/extension_repo_page.dart';
import 'package:jiruhub/views/widgets/extension/extension_card.dart';

class _Repository extends ExtensionRepoPageController {
  int reads = 0;
  @override
  Future<void> onRefresh() async {
    reads++;
    bundled = true;
    extensions = [
      for (final id in ['demo', 'other'])
        {
          'name': id,
          'package': id,
          'version': 'v0.2.4',
          'lang': 'es',
          'type': 'bangumi',
        },
    ];
  }
}

void main() {
  testWidgets(
    'desktop repo fits narrow widths and filters without network refresh',
    (tester) async {
      final controller =
          Get.put<ExtensionRepoPageController>(_Repository()) as _Repository;
      addTearDown(() {
        ExtensionUtils.installedExtensions.clear();
        Get.reset();
      });
      for (final id in ['demo', 'other']) {
        ExtensionUtils.installedExtensions[id] = Extension(
          name: id,
          package: id,
          version: id == 'demo' ? 'v0.1.9' : 'v0.3.0',
          author: '',
          license: '',
          webSite: 'https://example.invalid',
          lang: 'es',
          type: ExtensionType.bangumi,
        );
      }
      for (final width in [320.0, 560.0, 760.0]) {
        await tester.pumpWidget(
          fluent.FluentApp(
            home: Center(
              child: SizedBox(
                width: width,
                child: const Material(child: ExtensionRepoPage()),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(ExtensionCard), findsNWidgets(2));
        expect(find.text('extension-repo.upgrade'), findsOneWidget);
        await tester.enterText(find.byType(EditableText), '  other  ');
        await tester.pump();
        expect(find.byType(ExtensionCard), findsOneWidget);
        expect(find.text('extension-repo.upgrade'), findsNothing);
        await tester.enterText(find.byType(EditableText), '');
        await tester.pump();
        expect(find.byType(ExtensionCard), findsNWidgets(2));
        expect(controller.reads, 1);
      }
    },
  );
}
