import 'dart:async';

import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/utils/url_source.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/views/dialogs/add_url_source_dialog.dart';
import 'package:jiruhub/views/widgets/button.dart';

const _urlField = Key('add-url-source-url');
const _nameField = Key('add-url-source-name');
const _submit = Key('add-url-source-submit');
const _cancel = Key('add-url-source-cancel');
const _progress = Key('add-url-source-progress');
const _error = Key('add-url-source-error');
const _address = 'https://media.example.org/animation.mp4';

const _source = UrlSourceImport(
  script: '// verified test source',
  name: 'Open animation',
  package: 'test.openanimation',
  kind: UrlSourceKind.media,
  itemCount: 1,
);

Future<void> _openDialog(
  WidgetTester tester, {
  required UrlSourcePreparer prepare,
  required UrlSourceInstaller install,
  DiscoverCancellation? cancellation,
  GlobalKey<NavigatorState>? navigatorKey,
  void Function(bool?)? onClosed,
}) async {
  await tester.pumpWidget(
    fluent.FluentApp(
      navigatorKey: navigatorKey,
      home: Builder(
        builder: (context) => Center(
          child: fluent.Button(
            key: const Key('open-source-dialog'),
            onPressed: () async {
              final result = await showAddUrlSourceDialog(
                context: context,
                cancellation: cancellation,
                prepareSource: prepare,
                installSource: install,
              );
              onClosed?.call(result);
            },
            child: const Text('Open'),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('open-source-dialog')));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(_urlField), _address);
}

void main() {
  if (isStoreEdition) {
    testWidgets('Store lets the user choose the local reader for homepages', (
      tester,
    ) async {
      var calls = 0;
      await _openDialog(
        tester,
        prepare: (url, {name = '', cancellation}) async {
          calls++;
          return _source;
        },
        install: (_, {cancellation}) async {},
      );
      await tester.enterText(
        find.byKey(_urlField),
        'https://catalogue.example.org/',
      );
      await tester.pumpAndSettle();
      expect(calls, 0);
      final lookup = find.byType(fluent.Checkbox);
      expect(tester.widget<fluent.Checkbox>(lookup).checked, isTrue);
      await tester.tap(lookup);
      await tester.pumpAndSettle();
      expect(tester.widget<fluent.Checkbox>(lookup).checked, isFalse);
      await tester.tap(find.byKey(_submit));
      await tester.pumpAndSettle();
      expect(calls, 1);
    });
    return;
  }
  testWidgets('suggestions update without probing until the user submits', (
    tester,
  ) async {
    var calls = 0;
    await _openDialog(
      tester,
      prepare: (url, {name = '', cancellation}) async {
        calls++;
        expect(url, 'https://tioanime.com/');
        return _source;
      },
      install: (_, {cancellation}) async {},
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('MP4 · '), findsOneWidget);
    await tester.enterText(find.byKey(_urlField), 'catalogue.example');
    await tester.pumpAndSettle();
    expect(find.textContaining('HTML · JSON-LD'), findsOneWidget);
    await tester.enterText(find.byKey(_urlField), '');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('preset-tioAnime')));
    await tester.pumpAndSettle();
    expect(find.textContaining('TioAnime · '), findsOneWidget);
    expect(calls, 0);
    await tester.tap(find.byKey(_submit));
    await tester.pumpAndSettle();
    expect(calls, 1);
  });

  testWidgets(
    'a different script requires explicit confirmation for the same input',
    (tester) async {
      var checks = 0, writes = 0;
      await _openDialog(
        tester,
        prepare: (url, {name = '', cancellation}) async {
          checks++;
          return const UrlSourceImport(
            script: '// new',
            name: 'Example',
            package: 'example',
            kind: UrlSourceKind.catalog,
            itemCount: 2,
            existingDigest: 'different',
          );
        },
        install: (_, {cancellation}) async => writes++,
      );
      await tester.tap(find.byKey(_submit));
      await tester.pumpAndSettle();
      expect(writes, 0);
      expect(find.textContaining('example.js'), findsOneWidget);
      await tester.enterText(find.byKey(_nameField), 'Renamed');
      await tester.pumpAndSettle();
      expect(find.textContaining('example.js'), findsNothing);
      await tester.tap(find.byKey(_submit));
      await tester.pumpAndSettle();
      expect(writes, 0);
      await tester.tap(find.byKey(_submit));
      await tester.pumpAndSettle();
      expect(checks, 2);
      expect(writes, 1);
    },
  );

  testWidgets('waits for checks and installation and ignores double submit', (
    tester,
  ) async {
    final prepared = Completer<UrlSourceImport>();
    final installed = Completer<void>();
    DiscoverCancellation? operation;
    var prepareCalls = 0;
    var installCalls = 0;
    bool? closed;
    await _openDialog(
      tester,
      prepare: (url, {name = '', cancellation}) {
        prepareCalls++;
        expect(url, _address);
        expect(name, 'My animation');
        operation = cancellation;
        return prepared.future;
      },
      install: (source, {cancellation}) {
        installCalls++;
        expect(source, same(_source));
        expect(cancellation, same(operation));
        return installed.future;
      },
      onClosed: (value) => closed = value,
    );
    await tester.enterText(find.byKey(_nameField), '  My animation  ');
    await tester.tap(find.byKey(_submit));
    await tester.tap(find.byKey(_submit));
    await tester.pump();

    expect(prepareCalls, 1);
    expect(installCalls, 0);
    expect(find.byType(AddUrlSourceDialog), findsOneWidget);
    expect(find.byKey(_progress), findsOneWidget);
    expect(find.text('extension.add-source.checking'), findsOneWidget);
    expect(
      tester.widget<PlatformFilledButton>(find.byKey(_submit)).onPressed,
      isNull,
    );
    expect(
      tester.widget<fluent.TextBox>(find.byKey(_urlField)).enabled,
      isFalse,
    );

    prepared.complete(_source);
    await tester.pump();
    expect(installCalls, 1);
    expect(find.text('extension.add-source.installing'), findsOneWidget);
    expect(find.byType(AddUrlSourceDialog), findsOneWidget);
    expect(closed, isNull);

    installed.complete();
    await tester.pumpAndSettle();
    expect(closed, isTrue);
    expect(find.byType(AddUrlSourceDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });

  const errorKeys = {
    'invalid_url': 'invalid-url',
    'unsupported': 'unsupported',
    'empty_catalog': 'empty-catalog',
    'no_episodes': 'no-episodes',
    'timeout': 'timeout',
    'network': 'network',
    'blocked': 'blocked',
    'cancelled': 'cancelled',
    'install_failed': 'install-failed',
  };
  for (final entry in errorKeys.entries) {
    testWidgets('${entry.key} leaves an actionable inline error', (
      tester,
    ) async {
      var installCalls = 0;
      await _openDialog(
        tester,
        prepare: (url, {name = '', cancellation}) async {
          throw UrlSourceImportException(entry.key);
        },
        install: (source, {cancellation}) async => installCalls++,
      );
      await tester.tap(find.byKey(_submit));
      await tester.pumpAndSettle();

      expect(find.byType(AddUrlSourceDialog), findsOneWidget);
      expect(find.byKey(_progress), findsNothing);
      expect(find.byKey(_error), findsOneWidget);
      expect(find.text('extension.add-source.${entry.value}'), findsOneWidget);
      expect(installCalls, 0);
      expect(
        tester.widget<PlatformFilledButton>(find.byKey(_submit)).onPressed,
        isNotNull,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('correcting a failed URL clears the error and retries in place', (
    tester,
  ) async {
    var prepareCalls = 0;
    var installCalls = 0;
    await _openDialog(
      tester,
      prepare: (url, {name = '', cancellation}) async {
        prepareCalls++;
        if (prepareCalls == 1) {
          throw const UrlSourceImportException('invalid_url');
        }
        expect(url, _address);
        expect(name, 'Kept name');
        return _source;
      },
      install: (source, {cancellation}) async => installCalls++,
    );
    await tester.enterText(find.byKey(_urlField), 'not a URL');
    await tester.enterText(find.byKey(_nameField), 'Kept name');
    await tester.tap(find.byKey(_submit));
    await tester.pumpAndSettle();
    expect(find.byKey(_error), findsOneWidget);

    await tester.enterText(find.byKey(_urlField), _address);
    await tester.pump();
    expect(find.byKey(_error), findsNothing);
    await tester.tap(find.byKey(_submit));
    await tester.pumpAndSettle();
    expect(prepareCalls, 2);
    expect(installCalls, 1);
    expect(find.byType(AddUrlSourceDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed installation stays open and can be retried', (
    tester,
  ) async {
    var installCalls = 0;
    await _openDialog(
      tester,
      prepare: (url, {name = '', cancellation}) async => _source,
      install: (source, {cancellation}) async {
        installCalls++;
        if (installCalls == 1) throw StateError('private filesystem detail');
      },
    );
    await tester.tap(find.byKey(_submit));
    await tester.pumpAndSettle();

    expect(find.text('extension.add-source.install-failed'), findsOneWidget);
    expect(find.textContaining('private filesystem'), findsNothing);
    expect(find.byType(AddUrlSourceDialog), findsOneWidget);
    expect(find.byKey(_progress), findsNothing);
    await tester.tap(find.byKey(_submit));
    await tester.pumpAndSettle();
    expect(installCalls, 2);
    expect(find.byType(AddUrlSourceDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('cancel prevents installing a late detection result', (
    tester,
  ) async {
    final prepared = Completer<UrlSourceImport>();
    DiscoverCancellation? operation;
    var installCalls = 0;
    bool? closed;
    await _openDialog(
      tester,
      prepare: (url, {name = '', cancellation}) {
        operation = cancellation;
        return prepared.future;
      },
      install: (source, {cancellation}) async => installCalls++,
      onClosed: (value) => closed = value,
    );
    await tester.tap(find.byKey(_submit));
    await tester.pump();
    await tester.tap(find.byKey(_cancel));
    await tester.pumpAndSettle();
    expect(operation!.cancelled, isTrue);
    expect(closed, isFalse);

    prepared.complete(_source);
    await tester.pumpAndSettle();
    expect(installCalls, 0);
    expect(find.byType(AddUrlSourceDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('route dismissal cancels detection before a late result', (
    tester,
  ) async {
    final navigator = GlobalKey<NavigatorState>();
    final prepared = Completer<UrlSourceImport>();
    DiscoverCancellation? operation;
    var installCalls = 0;
    await _openDialog(
      tester,
      navigatorKey: navigator,
      prepare: (url, {name = '', cancellation}) {
        operation = cancellation;
        return prepared.future;
      },
      install: (source, {cancellation}) async => installCalls++,
    );
    await tester.tap(find.byKey(_submit));
    await tester.pump();
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(operation!.cancelled, isTrue);

    prepared.complete(_source);
    await tester.pumpAndSettle();
    expect(installCalls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('navigating away and back never revives an abandoned import', (
    tester,
  ) async {
    final navigator = GlobalKey<NavigatorState>();
    final prepared = Completer<UrlSourceImport>();
    DiscoverCancellation? operation;
    var installCalls = 0;
    await _openDialog(
      tester,
      navigatorKey: navigator,
      prepare: (url, {name = '', cancellation}) {
        operation = cancellation;
        return prepared.future;
      },
      install: (source, {cancellation}) async => installCalls++,
    );
    await tester.tap(find.byKey(_submit));
    await tester.pump();
    unawaited(
      navigator.currentState!.push(
        PageRouteBuilder<void>(
          transitionDuration: Duration.zero,
          reverseTransitionDuration: Duration.zero,
          pageBuilder: (_, __, ___) =>
              const Center(child: Text('Another page')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(operation!.cancelled, isTrue);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.text('extension.add-source.cancelled'), findsOneWidget);

    prepared.complete(_source);
    await tester.pumpAndSettle();
    expect(installCalls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('disposing the dialog cancels work and ignores late results', (
    tester,
  ) async {
    final prepared = Completer<UrlSourceImport>();
    DiscoverCancellation? operation;
    var installCalls = 0;
    await _openDialog(
      tester,
      prepare: (url, {name = '', cancellation}) {
        operation = cancellation;
        return prepared.future;
      },
      install: (source, {cancellation}) async => installCalls++,
    );
    await tester.tap(find.byKey(_submit));
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    expect(operation!.cancelled, isTrue);

    prepared.complete(_source);
    await tester.pumpAndSettle();
    expect(installCalls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('page cancellation reaches detection before installation', (
    tester,
  ) async {
    final owner = DiscoverCancellation();
    final prepared = Completer<UrlSourceImport>();
    DiscoverCancellation? operation;
    var installCalls = 0;
    await _openDialog(
      tester,
      cancellation: owner,
      prepare: (url, {name = '', cancellation}) {
        operation = cancellation;
        return prepared.future;
      },
      install: (source, {cancellation}) async => installCalls++,
    );
    await tester.tap(find.byKey(_submit));
    await tester.pump();
    owner.cancel();
    expect(operation!.cancelled, isTrue);

    prepared.complete(_source);
    await tester.pumpAndSettle();
    expect(installCalls, 0);
    expect(find.text('extension.add-source.cancelled'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('cancel is propagated to an installation already in progress', (
    tester,
  ) async {
    final beforeCommit = Completer<void>();
    DiscoverCancellation? operation;
    var committed = false;
    await _openDialog(
      tester,
      prepare: (url, {name = '', cancellation}) async => _source,
      install: (source, {cancellation}) async {
        operation = cancellation;
        await beforeCommit.future;
        cancellation!.throwIfCancelled();
        committed = true;
      },
    );
    await tester.tap(find.byKey(_submit));
    await tester.pump();
    expect(find.text('extension.add-source.installing'), findsOneWidget);
    await tester.tap(find.byKey(_cancel));
    await tester.pumpAndSettle();
    expect(operation!.cancelled, isTrue);

    beforeCommit.complete();
    await tester.pumpAndSettle();
    expect(committed, isFalse);
    expect(find.byType(AddUrlSourceDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
