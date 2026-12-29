import 'dart:collection';

import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/extension/extension_repo_controller.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/views/pages/extension/extension_repo_page.dart';
import 'package:jiruhub/views/widgets/extension/extension_card.dart';

class _ObservedEntry extends MapView<String, String> {
  _ObservedEntry(int index)
    : super({
        'package': 'entry$index',
        'name': 'Source $index',
        'lang': index.isOdd ? 'es' : 'en',
        'type': index.isOdd ? 'manga' : 'bangumi',
        'version': '1',
      });

  int iconReads = 0;
  @override
  String? operator [](Object? key) {
    if (key == 'icon') iconReads++;
    return super[key];
  }
}

class _Repository extends ExtensionRepoPageController {
  _Repository([this.entries]);
  final List<Map<String, String>>? entries;
  int reads = 0;
  @override
  Future<void> onRefresh() async {
    reads++;
    bundled = true;
    extensions =
        entries ??
        [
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
    'repo filters before preparing card metadata and only creates visible tiles',
    (tester) async {
      final entries = List.generate(1000, _ObservedEntry.new);
      final controller = _Repository(entries);
      Get.put<ExtensionRepoPageController>(controller);
      addTearDown(() => Get.reset());

      await tester.pumpWidget(
        const fluent.FluentApp(
          home: Center(
            child: SizedBox(
              width: 560,
              child: Material(child: ExtensionRepoPage()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        entries.where((e) => e.iconReads > 0).length,
        inInclusiveRange(1, 12),
      );
      expect(entries.last.iconReads, 0);
      final second = find.byKey(ObjectKey(entries[1]));
      final state = tester.state<State<ExtensionCard>>(second);
      await tester.enterText(find.byType(EditableText), 'Source 1');
      await tester.pumpAndSettle();
      expect(tester.state<State<ExtensionCard>>(second), same(state));

      await tester.enterText(find.byType(EditableText), '  sOuRcE 999 ');
      await tester.pumpAndSettle();
      expect(find.byType(ExtensionCard), findsOneWidget);
      expect(find.text('Source 999'), findsOneWidget);
      expect(entries.last.iconReads, greaterThan(0));
      expect(entries[500].iconReads, 0);
      controller.searchType.value = ExtensionType.bangumi;
      await tester.pumpAndSettle();
      expect(find.byType(ExtensionCard), findsNothing);
      controller.searchType.value = ExtensionType.manga;
      controller.searchLang.value = 'en';
      await tester.pumpAndSettle();
      expect(find.byType(ExtensionCard), findsNothing);
      controller.searchLang.value = 'es';
      await tester.pumpAndSettle();
      expect(find.byType(ExtensionCard), findsOneWidget);
      expect(controller.reads, 1);
    },
  );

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
