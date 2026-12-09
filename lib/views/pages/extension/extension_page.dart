import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/extension/extension_controller.dart';
import 'package:jiruhub/views/widgets/extension/extension_tile.dart';
import 'package:jiruhub/views/pages/extension/extension_repo_page.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/router.dart';
import 'package:jiruhub/utils/url_source.dart';
import 'package:jiruhub/views/widgets/button.dart';
import 'package:jiruhub/views/widgets/messenger.dart';
import 'package:jiruhub/views/widgets/platform_widget.dart';
import 'package:jiruhub/services/external_browser_service.dart';

class ExtensionPage extends StatefulWidget {
  const ExtensionPage({super.key});

  @override
  State<ExtensionPage> createState() => _ExtensionPageState();
}

class _ExtensionPageState extends State<ExtensionPage> {
  late ExtensionPageController c;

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
    c.isPageOpen = false;
    super.dispose();
  }

  Future<void> _addSource() async {
    String url = '';
    String name = '';
    final invalidUrl = ValueNotifier(false);
    final script = await showPlatformDialog(
      context: context,
      title: 'extension.add-source.title'.i18n,
      maxWidth: 500,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PlatformWidget(
            androidWidget: TextField(
              autofocus: true,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(
                labelText: 'extension.add-source.url'.i18n,
                hintText: 'https://…',
              ),
              onChanged: (value) {
                url = value;
                invalidUrl.value = false;
              },
            ),
            desktopWidget: fluent.TextBox(
              autofocus: true,
              placeholder: 'extension.add-source.url'.i18n,
              onChanged: (value) {
                url = value;
                invalidUrl.value = false;
              },
            ),
          ),
          const SizedBox(height: 12),
          PlatformWidget(
            androidWidget: TextField(
              decoration: InputDecoration(
                labelText: 'extension.add-source.name'.i18n,
              ),
              onChanged: (value) => name = value,
            ),
            desktopWidget: fluent.TextBox(
              placeholder: 'extension.add-source.name'.i18n,
              onChanged: (value) => name = value,
            ),
          ),
          const SizedBox(height: 12),
          ValueListenableBuilder<bool>(
            valueListenable: invalidUrl,
            builder: (context, invalid, _) => Text(
              invalid
                  ? 'extension.add-source.invalid-url'.i18n
                  : 'extension.add-source.help'.i18n,
            ),
          ),
        ],
      ),
      actions: [
        Builder(
          builder: (dialogContext) => PlatformButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text('common.cancel'.i18n),
          ),
        ),
        Builder(
          builder: (dialogContext) => PlatformFilledButton(
            onPressed: () {
              try {
                final script = buildUrlSourceScript(url, name: name);
                Navigator.of(dialogContext).pop(script);
              } on FormatException {
                invalidUrl.value = true;
              }
            },
            child: Text('extension.add-source.title'.i18n),
          ),
        ),
      ],
    );
    if (script is! String || !mounted) return;
    try {
      final source = await resolveUrlSourceScript(url, script);
      if (!mounted) return;
      await ExtensionUtils.installByScript(source, context);
    } catch (_) {
      // The installer shows its error in the extension page.
    }
  }

  // 导入扩展对话框
  _importDialog() {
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
            final script = File(path).readAsStringSync();
            await ExtensionUtils.installByScript(script, context);
            RouterUtils.pop();
          },
        ),
      ],
    );
  }

  // 加载错误对话框
  _loadErrorDialog() {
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

  Widget _buildAndroid(BuildContext context) {
    return Obx(() {
      return Scaffold(
        appBar: AppBar(
          title: Text('common.extension'.i18n),
          actions: [
            if (c.errors.isNotEmpty)
              IconButton(
                icon: const Icon(Icons.error),
                onPressed: () => _loadErrorDialog(),
              ),
            IconButton(
              onPressed: () => _importDialog(),
              icon: const Icon(Icons.add),
            ),
            IconButton(
              onPressed: () {
                Get.to(
                  () => const ExtensionRepoPage(),
                );
              },
              icon: const Icon(Icons.download),
            )
          ],
        ),
        body: ListView(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: PlatformFilledButton(
                  onPressed: _addSource,
                  child: Text('extension.add-source.title'.i18n),
                ),
              ),
            ),
            if (c.extensions.isEmpty)
              SizedBox(
                height: 300,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text('common.no-extension'.i18n),
                  ],
                ),
              ),
            for (final ext in c.extensions.values)
              ExtensionTile(ext, key: ValueKey(ext.package)),
          ],
        ),
      );
    });
  }

  Widget _buildDesktop(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Obx(
        () => Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'common.extension'.i18n,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                PlatformFilledButton(
                  onPressed: _addSource,
                  child: Text('extension.add-source.title'.i18n),
                ),
                const SizedBox(width: 8),
                // 错误按钮
                if (c.errors.isNotEmpty)
                  fluent.IconButton(
                    icon: const Icon(fluent.FluentIcons.error),
                    onPressed: () {
                      _loadErrorDialog();
                    },
                  ),
                // 导入按钮
                fluent.IconButton(
                  icon: const Icon(fluent.FluentIcons.add_space_before),
                  onPressed: () {
                    _importDialog();
                  },
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (c.extensions.isEmpty)
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text('common.no-extension'.i18n),
                    const SizedBox(height: 8),
                    fluent.FilledButton(
                      child: Text(
                        'common.extension-repo'.i18n,
                      ),
                      onPressed: () {
                        router.push('/extension_repo');
                      },
                    )
                  ],
                ),
              ),
            Expanded(
              child: ListView(
                children: [
                  for (final ext in c.extensions.values)
                    Container(
                      key: ValueKey(ext.package),
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ExtensionTile(ext),
                    ),
                ],
              ),
            )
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
