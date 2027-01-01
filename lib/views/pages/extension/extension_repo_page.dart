import 'package:jiruhub/views/widgets/shell/section_heading.dart';
import 'package:easy_refresh/easy_refresh.dart';
import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/controllers/extension/extension_repo_controller.dart';
import 'package:jiruhub/views/widgets/extension/extension_card.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/views/widgets/button.dart';
import 'package:jiruhub/views/widgets/platform_widget.dart';
import 'package:jiruhub/views/widgets/progress.dart';
import 'package:jiruhub/views/widgets/search_appbar.dart';

class ExtensionRepoPage extends StatefulWidget {
  const ExtensionRepoPage({super.key});

  @override
  State<ExtensionRepoPage> createState() => _ExtensionRepoPageState();
}

class _ExtensionRepoPageState extends State<ExtensionRepoPage> {
  late final ExtensionRepoPageController c;
  late final TextEditingController _query;

  @override
  void initState() {
    super.initState();
    c = Get.put(ExtensionRepoPageController());
    _query = TextEditingController(text: c.search.value);
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  // 筛选 dialog
  void _filterDialog() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (context) {
        return Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: double.infinity,
                child: Obx(
                  () => SegmentedButton<ExtensionType?>(
                    segments: [
                      ButtonSegment(
                        value: null,
                        label: Text('common.show-all'.i18n),
                      ),
                      ButtonSegment(
                        value: ExtensionType.bangumi,
                        label: Text('extension-type.video'.i18n),
                      ),
                      ButtonSegment(
                        value: ExtensionType.manga,
                        label: Text('extension-type.comic'.i18n),
                      ),
                      ButtonSegment(
                        value: ExtensionType.fikushon,
                        label: Text('extension-type.novel'.i18n),
                      ),
                    ],
                    selected: <ExtensionType?>{c.searchType.value},
                    onSelectionChanged: (value) {
                      c.searchType.value = value.first;
                      Get.back<void>();
                    },
                    showSelectedIcon: false,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  static final _types = ExtensionType.values.asNameMap();

  Widget _content() {
    if (c.isLoading.value) {
      return const Center(child: ProgressRing());
    }
    if (c.isError.value) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('extension-repo.error'.i18n),
            const SizedBox(height: 8),
            fluent.Padding(
              padding: const EdgeInsets.all(8.0),
              child: Text(
                'extension-repo.error-tips'.i18n,
                style: const TextStyle(fontSize: 12),
              ),
            ),
            const SizedBox(height: 13),
            PlatformFilledButton(
              child: Text('common.retry'.i18n),
              onPressed: () {
                c.onRefresh();
              },
            ),
          ],
        ),
      );
    }

    // Read the reactive filters once, even when no records currently match.
    final query = c.search.value.trim().toLowerCase();
    final language = c.searchLang.value;
    final filter = c.searchType.value;
    final bundled = c.bundled, official = c.officialIndex;
    final entries = <Map<String, String>>[];
    final indices = Map<Map<String, String>, int>.identity();
    ExtensionType typeOf(Map<String, String> entry) =>
        _types[entry['type']] ?? ExtensionType.bangumi;
    for (final entry in c.extensions) {
      final name = entry['name'], lang = entry['lang'];
      if (name == null ||
          lang == null ||
          entry['package'] == null ||
          entry['version'] == null ||
          (language != 'all' && language != lang) ||
          (filter != null && typeOf(entry) != filter) ||
          (query.isNotEmpty && !name.toLowerCase().contains(query))) {
        continue;
      }
      indices[entry] = entries.length;
      entries.add(entry);
    }

    if (entries.isEmpty) {
      return Center(child: Text('extension-repo.empty'.i18n));
    }

    // Filtering reuses the same record but can move it to another slot.
    // A refreshed index supplies fresh records, even for the same package.
    int? indexOf(Key key) => key is ObjectKey ? indices[key.value] : null;
    Widget buildCard(BuildContext context, int index) {
      final entry = entries[index];
      return ExtensionCard(
        key: ObjectKey(entry),
        name: entry['name']!,
        icon: entry['icon'],
        version: entry['version']!,
        package: entry['package']!,
        lang: entry['lang']!,
        url: entry['url'],
        digest: entry['sha256'],
        bundled: bundled,
        officialIndex: official,
        webSite: entry['webSite'],
        license: entry['license'],
        description: entry['description'],
        nsfw: entry['nsfw'] == 'true',
        type: typeOf(entry),
      );
    }

    final grid = PlatformBuildWidget(
      androidBuilder: (context) => LayoutBuilder(builder: (context, box) {
        const padding = EdgeInsets.fromLTRB(14, 8, 14, 18);
        final columns = ((box.maxWidth - 14) ~/ 324).clamp(1, 10);
        if (columns == 1 || MediaQuery.textScalerOf(context).scale(16) > 18) {
          return ListView.builder(
            padding: padding,
            itemBuilder: (context, index) => Padding(
              key: ObjectKey(entries[index]),
              padding: const EdgeInsets.only(bottom: 12),
              child: buildCard(context, index),
            ),
            itemCount: entries.length,
            findChildIndexCallback: indexOf,
          );
        }
        return GridView.builder(
          padding: padding,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns, mainAxisExtent: 232,
            crossAxisSpacing: 14, mainAxisSpacing: 14,
          ),
          itemBuilder: buildCard,
          itemCount: entries.length,
          findChildIndexCallback: indexOf,
        );
      }),
      desktopBuilder: (context) => LayoutBuilder(
        builder: (context, constraints) {
          final count = ((constraints.maxWidth + 16) ~/ 280).clamp(1, 10);
          return GridView.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: count,
              mainAxisExtent: 272,
              crossAxisSpacing: 16,
              mainAxisSpacing: 16,
            ),
            itemBuilder: buildCard,
            itemCount: entries.length,
            findChildIndexCallback: indexOf,
          );
        },
      ),
    );
    if (!bundled) return grid;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
          child: Text('extension-repo.bundled'.i18n),
        ),
        Expanded(child: grid),
      ],
    );
  }

  Widget _buildAndroid(BuildContext context) {
    return Scaffold(
      appBar: SearchAppBar(
        title: 'common.extension-repo'.i18n,
        textEditingController: _query,
        onChanged: (value) => c.search.value = value.trim(),
        onSubmitted: (value) => c.search.value = value.trim(),
        actions: [
          IconButton(
            icon: const Icon(Icons.filter_list),
            onPressed: () {
              _filterDialog();
            },
          ),
        ],
      ),
      body: EasyRefresh(
        onRefresh: c.onRefresh,
        header: const ClassicHeader(showText: false, showMessage: false),
        child: Obx(_content),
      ),
    );
  }

  Widget _buildDesktop(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 16, right: 16, top: 16),
      child: Column(
        children: [
          SizedBox(
            width: double.infinity,
            child: Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SectionHeading('common.extension-repo'.i18n),
                Obx(
                  () => fluent.ComboBox<String>(
                    items: [
                      fluent.ComboBoxItem(
                        value: 'all',
                        child: Text('common.show-all'.i18n),
                      ),
                      const fluent.ComboBoxItem(
                        value: 'en',
                        child: Text('English'),
                      ),
                      const fluent.ComboBoxItem(
                        value: 'es',
                        child: Text('Español'),
                      ),
                      const fluent.ComboBoxItem(value: 'zh', child: Text('中文')),
                      const fluent.ComboBoxItem(
                        value: 'ja',
                        child: Text('日本語'),
                      ),
                      const fluent.ComboBoxItem(
                        value: 'ko',
                        child: Text('한국어'),
                      ),
                      const fluent.ComboBoxItem(
                        value: 'hi',
                        child: Text('हिन्दी'),
                      ),
                      const fluent.ComboBoxItem(
                        value: 'ru',
                        child: Text('Русский'),
                      ),
                    ],
                    value: c.searchLang.value,
                    onChanged: (value) {
                      c.searchLang.value = value ?? 'all';
                    },
                  ),
                ),
                Obx(
                  () => fluent.ComboBox<String>(
                    items: [
                      fluent.ComboBoxItem(
                        value: "all",
                        child: Text('common.show-all'.i18n),
                      ),
                      fluent.ComboBoxItem(
                        value: ExtensionType.bangumi.toString(),
                        child: Text('extension-type.video'.i18n),
                      ),
                      fluent.ComboBoxItem(
                        value: ExtensionType.manga.toString(),
                        child: Text('extension-type.comic'.i18n),
                      ),
                      fluent.ComboBoxItem(
                        value: ExtensionType.fikushon.toString(),
                        child: Text('extension-type.novel'.i18n),
                      ),
                    ],
                    value: c.searchType.value?.toString() ?? "all",
                    onChanged: (value) {
                      if (value == "all") {
                        c.searchType.value = null;
                        return;
                      }
                      c.searchType.value = ExtensionType.values.firstWhere(
                        (element) => element.toString() == value,
                      );
                    },
                  ),
                ),
                SizedBox(
                  width: 200,
                  child: fluent.TextBox(
                    controller: _query,
                    placeholder: 'common.search'.i18n,
                    onChanged: (value) => c.search.value = value.trim(),
                  ),
                ),
                fluent.IconButton(
                  icon: const Icon(fluent.FluentIcons.refresh),
                  onPressed: c.onRefresh,
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Expanded(child: Obx(_content)),
        ],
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
