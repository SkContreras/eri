import 'package:flutter/material.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/services/user_repository.dart';

/// No repository or script is fetched while this panel is visible.
class StoreCatalogBanner extends StatelessWidget {
  const StoreCatalogBanner({
    super.key,
    required this.es,
    required this.open,
    required this.tutorial,
  });

  final bool es;
  final VoidCallback open, tutorial;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Color.alphaBlend(
          colors.primary.withValues(alpha: .07),
          colors.surfaceContainer,
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: colors.primary.withValues(alpha: .24)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
        child: Wrap(
          spacing: 18,
          runSpacing: 12,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.extension_rounded, color: colors.primary, size: 30),
                const SizedBox(width: 14),
                Flexible(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        es ? 'Catálogo de Sameeri' : 'Sameeri catalog',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      SelectableText(
                        UserRepository.suggested,
                        textDirection: TextDirection.ltr,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                FilledButton.icon(
                  key: const Key('open-store-catalog'),
                  onPressed: open,
                  icon: const Icon(Icons.grid_view_rounded, size: 18),
                  label: Text(es ? 'Ver catálogo' : 'Browse catalog'),
                ),
                TextButton.icon(
                  key: const Key('store-extension-tutorial'),
                  onPressed: tutorial,
                  icon: const Icon(Icons.auto_stories_outlined, size: 18),
                  label: const Text('Tutorial'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class StoreCatalogList extends StatelessWidget {
  const StoreCatalogList({
    super.key,
    required this.es,
    required this.repo,
    required this.search,
    required this.refresh,
    required this.choose,
  });

  final bool es;
  final UserRepository repo;
  final TextEditingController search;
  final VoidCallback refresh;
  final void Function(RepositoryEntry, {required bool install}) choose;

  String _type(RepositoryEntry row) => switch (row.type) {
    ExtensionType.bangumi => 'Anime',
    ExtensionType.manga => 'Manga',
    ExtensionType.fikushon => es ? 'Novela' : 'Novel',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return ValueListenableBuilder(
      valueListenable: search,
      builder: (context, value, _) {
        final term = value.text.toLowerCase().trim();
        final rows = repo.entries
            .where(
              (row) => '${row.name} ${row.author} ${row.package} ${_type(row)}'
                  .toLowerCase()
                  .contains(term),
            )
            .toList();
        return ListView(
          primary: false,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: search,
                    decoration: InputDecoration(
                      hintText: es
                          ? 'Buscar por nombre, autor o tipo'
                          : 'Search by name, author or type',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: term.isEmpty
                          ? null
                          : IconButton(
                              tooltip: es ? 'Borrar búsqueda' : 'Clear search',
                              icon: const Icon(Icons.clear),
                              onPressed: search.clear,
                            ),
                      isDense: true,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                IconButton(
                  tooltip: es ? 'Actualizar catálogo' : 'Refresh catalog',
                  onPressed: refresh,
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.shield_outlined, size: 18, color: colors.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    es
                        ? 'Al instalar, autorizas código JavaScript que puede enviar datos por Internet. Instala solo extensiones de confianza.'
                        : 'Installing allows JavaScript that can send data over the internet. Only install extensions you trust.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (rows.isEmpty)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Center(
                  child: Text(es ? 'Sin resultados' : 'No matches'),
                ),
              ),
            for (final row in rows) ...[
              const Divider(height: 1),
              _item(context, row),
            ],
          ],
        );
      },
    );
  }

  Widget _item(BuildContext context, RepositoryEntry row) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final status = row.status;
    final info = Row(
      children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: colors.primary.withValues(alpha: .11),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(
            row.type == ExtensionType.bangumi
                ? Icons.live_tv_rounded
                : Icons.menu_book_rounded,
            color: colors.primary,
            size: 21,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                row.name,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                '${_type(row)} · ${row.author} · ${row.version}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );
    final actions = switch (status) {
      RepositoryStatus.available => Wrap(
        spacing: 4,
        runSpacing: 4,
        children: [
          TextButton(
            key: ValueKey('review-${row.package}'),
            onPressed: () => choose(row, install: false),
            child: Text(es ? 'Revisar' : 'Review'),
          ),
          FilledButton.icon(
            key: ValueKey('install-${row.package}'),
            onPressed: () => choose(row, install: true),
            icon: const Icon(Icons.download_rounded, size: 17),
            label: Text(es ? 'Instalar' : 'Install'),
          ),
        ],
      ),
      RepositoryStatus.update => OutlinedButton(
        onPressed: () => choose(row, install: false),
        child: Text(es ? 'Revisar actualización' : 'Review update'),
      ),
      RepositoryStatus.current => TextButton.icon(
        onPressed: null,
        style: TextButton.styleFrom(disabledForegroundColor: colors.secondary),
        icon: const Icon(Icons.check_circle_outline_rounded, size: 19),
        label: Text(es ? 'Instalada' : 'Installed'),
      ),
      RepositoryStatus.conflict => Text(
        es ? 'Copia local diferente' : 'Different local copy',
      ),
    };
    return Padding(
      key: ValueKey(row.package),
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: LayoutBuilder(
        builder: (context, box) {
          if (box.maxWidth < 465 ||
              MediaQuery.textScalerOf(context).scale(14) > 18) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [info, const SizedBox(height: 6), actions],
            );
          }
          return Row(
            children: [
              Expanded(child: info),
              const SizedBox(width: 10),
              actions,
            ],
          );
        },
      ),
    );
  }
}
