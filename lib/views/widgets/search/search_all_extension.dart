import 'package:jiruhub/views/widgets/shell/eri_guide.dart';
import 'package:jiruhub/views/widgets/home/first_source.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:flutter/material.dart';
import 'package:jiruhub/controllers/search_controller.dart';
import 'package:jiruhub/views/widgets/search/search_all_tile.dart';
import 'package:jiruhub/utils/i18n.dart';

class SearchAllExtSearch extends StatefulWidget {
  const SearchAllExtSearch({
    super.key,
    required this.kw,
    required this.runtimeList,
    required this.onClickMore,
    this.type,
  });
  final String kw;
  final ExtensionType? type;
  final List<SearchResult> runtimeList;
  final ValueChanged<int> onClickMore;

  @override
  State<SearchAllExtSearch> createState() => _SearchAllExtSearchState();
}

class _SearchAllExtSearchState extends State<SearchAllExtSearch> {
  @override
  Widget build(BuildContext context) {
    if (widget.runtimeList.isEmpty) {
      final es = eriSpanish(context);
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 24),
        child: Column(
          children: [
            Icon(
              Icons.add_link_rounded,
              size: 38,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(height: 14),
            Text(
              es
                  ? 'Necesitas una fuente para buscar aquí'
                  : 'This search needs a source',
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              es
                  ? 'Agrega un catálogo para esta categoría o prueba con otro tipo de contenido.'
                  : 'Add a catalog for this category or try another content type.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 18),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              alignment: WrapAlignment.center,
              children: [
                FilledButton.icon(
                  icon: const Icon(Icons.add_rounded),
                  onPressed: () => chooseFirstSource(
                    context,
                    type: widget.type,
                    query: widget.kw,
                  ),
                  label: Text('extension.add-source.title'.i18n),
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.grid_view_rounded, size: 18),
                  onPressed: () => openEriPage(context, '/extension'),
                  label: Text('common.extension'.i18n),
                ),
                TextButton(
                  onPressed: () =>
                      showEriGuide(context, topic: GuideTopic.source),
                  child: Text(es ? '¿Qué es una fuente?' : 'What is a source?'),
                ),
              ],
            ),
          ],
        ),
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        children: [
          for (var index = 0; index < widget.runtimeList.length; index++)
            SearchAllTile(
              kw: widget.kw,
              searchResult: widget.runtimeList[index],
              onClickMore: () {
                widget.onClickMore(index);
              },
            ),
        ],
      ),
    );
  }
}
