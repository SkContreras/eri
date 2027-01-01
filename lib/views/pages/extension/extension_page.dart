import 'package:jiruhub/edition.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/views/widgets/shell/empty_section.dart';
import 'package:jiruhub/views/widgets/shell/eri_guide.dart';
import 'package:jiruhub/views/widgets/shell/section_heading.dart';

import 'package:file_picker/file_picker.dart';
import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/extension/extension_controller.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/views/widgets/home/first_source.dart';
import 'package:jiruhub/views/dialogs/create_source_dialog.dart';
import 'package:jiruhub/views/dialogs/extension_repositories.dart';
import 'package:jiruhub/views/widgets/extension/extension_tile.dart';
import 'package:jiruhub/views/widgets/extension/store_catalog.dart';
import 'package:jiruhub/views/pages/extension/extension_repo_page.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/router.dart';
import 'package:jiruhub/views/widgets/button.dart';
import 'package:jiruhub/views/widgets/messenger.dart';
import 'package:jiruhub/views/widgets/platform_widget.dart';
import 'package:jiruhub/services/external_browser_service.dart';
import 'package:jiruhub/services/watch_party/cloud_config.dart';

class ExtensionPage extends StatefulWidget {
  const ExtensionPage({super.key});

  @override
  State<ExtensionPage> createState() => _ExtensionPageState();
}

class _ExtensionPageState extends State<ExtensionPage> {
  late ExtensionPageController c;
  DiscoverCancellation? _sourceImportCancellation;

  @override
  void initState() {
    c = Get.put(ExtensionPageController());
    c.isPageOpen = true;
    if (c.needRefresh) {
      c.onRefresh();
    }
    super.initState();
  }

  @override
  void dispose() {
    _sourceImportCancellation?.cancel();
    c.isPageOpen = false;
    super.dispose();
  }

  Future<void> _addSource({bool create = false}) async {
    if (_sourceImportCancellation != null) return;
    final cancellation = DiscoverCancellation(isCurrent: () => mounted);
    _sourceImportCancellation = cancellation;
    try {
      if (create) {
        final saved = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (_) => CreateSourceDialog(cancellation: cancellation),
        );
        if (mounted && saved == true) {
          showPlatformSnackbar(context: context, content: 'extension.create-source.saved'.i18n);
        }
      } else {
        final added = await chooseFirstSource(
          context,
          cancellation: cancellation,
        );
        if (mounted && added) {
          showPlatformSnackbar(context: context,
            content: 'extension.add-source.success'.i18n,
            severity: fluent.InfoBarSeverity.success);
        }
      }
    } finally {
      cancellation.cancel();
      if (identical(_sourceImportCancellation, cancellation)) {
        _sourceImportCancellation = null;
      }
    }
  }

  // 导入扩展对话框
  void _importDialog() {
    String url = '';
    showPlatformDialog(
      context: context,
      title: 'extension.import.title'.i18n,
      maxWidth: 500,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PlatformWidget(
            androidWidget: TextField(
              decoration: InputDecoration(
                labelText: 'extension.import.url-label'.i18n,
                hintText: "https://example.com/extension.js",
              ),
              onChanged: (value) {
                url = value;
              },
            ),
            desktopWidget: Row(
              children: [
                Expanded(
                    child: fluent.TextBox(
                  placeholder: 'extension.import.url-label'.i18n,
                  onChanged: (value) {
                    url = value;
                  },
                )),
                const SizedBox(width: 8),
                fluent.Tooltip(
                  message: 'extension.import.extension-dir'.i18n,
                  child: fluent.IconButton(
                    icon: const Icon(fluent.FluentIcons.fabric_folder),
                    onPressed: () async {
                      RouterUtils.pop();
                      // 定位目录
                      final dir = ExtensionUtils.extensionsDir;
                      final uri = Uri.directory(dir);
                      await ExternalBrowserService.open(uri);
                    },
                  ),
                )
              ],
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              const Icon(fluent.FluentIcons.error),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  "extension.import.tips".i18n,
                  softWrap: true,
                ),
              )
            ],
          ),
        ],
      ),
      actions: [
        PlatformButton(
          onPressed: () {
            RouterUtils.pop();
          },
          child: Text('common.cancel'.i18n),
        ),
        PlatformFilledButton(
          onPressed: () async {
            RouterUtils.pop();
            await ExtensionUtils.install(url, context);
          },
          child: Text('extension.import.import-by-url'.i18n),
        ),
        PlatformFilledButton(
          child: Text('extension.import.import-by-local'.i18n),
          onPressed: () async {
            FilePickerResult? result = await FilePicker.platform.pickFiles(
              type: FileType.custom,
              allowedExtensions: ['js'],
            );
            if (result == null || !mounted) {
              return;
            }
            final path = result.files.single.path;
            if (path == null) {
              return;
            }
            RouterUtils.pop();
            if (mounted) await ExtensionUtils.installFile(path, context);
          },
        ),
      ],
    );
  }

  // 加载错误对话框
  void _loadErrorDialog() {
    showPlatformDialog(
      context: context,
      title: 'extension.error-dialog'.i18n,
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 输出key 和 value
            for (final e in c.errors.entries)
              PlatformWidget(
                androidWidget: Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      "${e.key}: ${e.value}",
                    ),
                  ),
                ),
                desktopWidget: fluent.Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    "${e.key}: ${e.value}",
                  ),
                ),
              ),
          ],
        ),
      ),
      actions: [
        PlatformButton(
          onPressed: () {
            RouterUtils.pop();
          },
          child: Text('common.confirm'.i18n),
        ),
      ],
    );
  }

  Widget _sourceActions({List<Widget> trailing = const []}) => Wrap(
    spacing: 8,
    runSpacing: 8,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      FilledButton.icon(
        onPressed: _addSource,
        icon: const Icon(Icons.add, size: 18),
        label: Text('extension.add-source.title'.i18n),
      ),
      OutlinedButton.icon(
        key: const Key('create-source'),
        onPressed: () => _addSource(create: true),
        icon: const Icon(Icons.code, size: 18),
        label: Text('extension.create-source.title'.i18n),
      ),
      if (isStoreEdition)
        OutlinedButton.icon(
          key: const Key('extension-repositories'),
          icon: const Icon(Icons.inventory_2_outlined, size: 18),
          onPressed: () => showExtensionRepositories(context),
          label: Text(JiruHubStorage.getSetting(SettingKey.language) == 'es'
              ? 'Repositorios' : 'Repositories'),
        ),
      ...trailing,
    ],
  );

  Widget _buildAndroid(BuildContext context) {
    final es = eriSpanish(context);
    final inset = MediaQuery.sizeOf(context).width < 640 ? 14.0 : 24.0;
    return Obx(() {
      final items = c.extensions.values.toList(growable: false);
      return CustomScrollView(slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(inset, 14, inset, 16),
          sliver: SliverToBoxAdapter(child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Expanded(child: SectionHeading('common.extension'.i18n)),
                if (c.errors.isNotEmpty)
                  IconButton(icon: const Icon(Icons.error_outline), onPressed: _loadErrorDialog),
                IconButton(
                  onPressed: _importDialog,
                  tooltip: 'extension.import.title'.i18n,
                  icon: const Icon(Icons.file_upload_outlined),
                ),
              ]),
              const SizedBox(height: 12),
              _sourceActions(trailing: [
                if (!isStoreEdition) ...[
                  OutlinedButton.icon(
                    icon: const Icon(Icons.inventory_2_outlined, size: 18),
                    label: Text(es ? 'Repositorio' : 'Repository'),
                    onPressed: () => Get.to<void>(() => const ExtensionRepoPage()),
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.open_in_new, size: 18),
                    label: Text(es ? 'Catálogo web' : 'Web catalog'),
                    onPressed: () => ExternalBrowserService.open(Uri.parse('$partySite/extensiones')),
                  ),
                ],
              ]),
            ],
          )),
        ),
        if (items.isEmpty)
          SliverFillRemaining(hasScrollBody: false, child: EmptySection(
            icon: Icons.extension_outlined,
            title: 'common.no-extension'.i18n,
            description: es ? 'Agrega una fuente para explorar su catálogo.' : 'Add a source to browse its catalog.',
          ))
        else
          SliverPadding(
            padding: EdgeInsets.fromLTRB(inset, 0, inset, 16),
            sliver: SliverList.builder(
              itemCount: items.length,
              itemBuilder: (_, i) => Padding(
                key: ValueKey(items[i].package),
                padding: const EdgeInsets.only(bottom: 8),
                child: ExtensionTile(items[i]),
              ),
            ),
          ),
      ]);
    });
  }

  Widget _installedExtensions(List<Extension> items) => ListView.builder(
    itemCount: items.length,
    itemBuilder: (context, i) {
      final item = items[i];
      return Padding(
        key: ValueKey(item.package),
        padding: const EdgeInsets.only(bottom: 8),
        child: ExtensionTile(item),
      );
    },
  );

  Widget _buildDesktop(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 18, 24, 16),
      child: Obx(
        () => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SectionHeading('common.extension'.i18n),
                _sourceActions(trailing: [
                  if (!isStoreEdition)
                    OutlinedButton.icon(
                      icon: const Icon(Icons.open_in_new, size: 18),
                      label: Text(Localizations.localeOf(context).languageCode == 'es'
                          ? 'Catálogo web' : 'Web catalog'),
                      onPressed: () => ExternalBrowserService.open(Uri.parse('$partySite/extensiones')),
                    ),
                  if (c.errors.isNotEmpty)
                    fluent.IconButton(
                      icon: const Icon(fluent.FluentIcons.error),
                      onPressed: _loadErrorDialog,
                    ),
                  fluent.Tooltip(
                    message: 'extension.import.title'.i18n,
                    child: fluent.IconButton(
                      icon: const Icon(Icons.file_upload_outlined),
                      onPressed: _importDialog,
                    ),
                  ),
                ]),
              ],
            ),
            const SizedBox(height: 16),
            if (isStoreEdition) ...[
              StoreCatalogBanner(
                es: eriSpanish(context),
                open: () => showExtensionRepositories(context, suggested: true),
                tutorial: () => showEriGuide(context, topic: GuideTopic.repository),
              ),
              const SizedBox(height: 12),
            ],
            Expanded(
              child: c.extensions.isEmpty
                  ? EmptySection(
                      icon: Icons.extension_outlined,
                      title: 'common.no-extension'.i18n,
                      description: isStoreEdition
                          ? (eriSpanish(context) ? 'Pulsa «Ver catálogo» para instalar una extensión o «Agregar fuente» para usar tu propio enlace.'
                              : 'Select “Browse catalog” to install an extension or “Add source” to use your own link.')
                          : (eriSpanish(context) ? 'Elige un catálogo incluido en Eri o usa tu propio enlace.'
                              : 'Choose a catalog bundled with Eri or use your own link.'),
                      action: isStoreEdition
                          ? TextButton.icon(
                              icon: const Icon(Icons.policy_outlined, size: 18),
                              onPressed: () => ExternalBrowserService.open(
                                Uri.parse(serviceTermsUrl),
                              ),
                              label: Text('extension.add-source.terms'.i18n),
                            )
                          : OutlinedButton.icon(
                              icon: const Icon(Icons.add_rounded, size: 18),
                              onPressed: _addSource,
                              label: Text(eriSpanish(context) ? 'Ver fuentes disponibles' : 'See available sources'),
                            ),
                    )
                  : _installedExtensions(c.extensions.values.toList(growable: false)),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PlatformBuildWidget(
      androidBuilder: _buildAndroid,
      desktopBuilder: _buildDesktop,
    );
  }
}
